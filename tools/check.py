"""Consistency checks CI runs on every pull request, push and release tag:

- every file the TOC loads exists (following XML includes);
- every Lua file in the addon folder (outside Libs) is in the TOC, and tools/install.py installs every file there;
- the patch notes load, each entry has a version (x.y.z) and a date (YYYY-MM-DD), newest first, no repeats;
- the TOC's ## Version is the newest patch notes entry's version (a prerelease such as 1.2.0-beta.1 matches 1.2.0);
- CHANGELOG.md is up to date with the patch notes;
- with --tag vX: the tag is the TOC's version;
- with --base REF: the pull request leaves the patch notes' entries and the TOC's version alone (so CHANGELOG.md too).
  A release pull request (--release; CI passes it only for release/* branches of this repository) adds one entry on
  top and keeps every shipped entry, in order, with its version and date. Releases write those; see .claude/skills/release. (PatchNotes.lua's code
  and comments may change.) With --notes-fix (CI passes it for the maintainer's patch-notes-fix label), edits to shipped
  entries are a warning, to correct mistakes.

Usage: python tools/check.py [--tag vX.Y.Z] [--base REF [--release | --notes-fix]]
"""
from pathlib import Path
import bisect
import os
import re
import subprocess
import sys

PROJECT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(PROJECT / 'tools'))
sys.path.insert(0, str(PROJECT / 'tools' / 'mockgame'))
import changelog  # noqa: E402
import install  # noqa: E402
from harness import toc_files  # noqa: E402

ADDON = PROJECT / 'HastesSuperTweaks'
TOC = ADDON / 'HastesSuperTweaks.toc'
NOTES = 'HastesSuperTweaks/PatchNotes.lua'
VERSION = re.compile(r'^(\d+)\.(\d+)\.(\d+)$')
errors = []


def error(message, file=None):
    errors.append(message)
    print(f'::error{" file=" + file if file else ""}::{message}' if 'GITHUB_ACTIONS' in os.environ
          else f'error: {message}')


def arg(name):
    return sys.argv[sys.argv.index(name) + 1] if name in sys.argv else None


def toc_version(text):
    match = re.search(r'^## Version:\s*(\S+)\s*$', text, re.M)
    return match.group(1) if match else None


CACHE_SKIP_OBJ = {'p', 'self', 'db', 'info', 'item', 'row', 'entry', 'record', 'slot', 'saved', 'old', 'was', 'cur', 'job', 'theirs'}
# Identities and labels, not cached drawing values: a branch comparing one is not a dirty check.
CACHE_SKIP_FIELD = {'mode', 'state', 'kind', 'type', 'key', 'keyStr', 'id', 'itemID', 'name', 'link', 'slot', 'index',
    'count', 'size', 'width', 'height', 'map', 'faction', 'standing'}
# A cached field compared with a new value (a name or a path): `t.x ~= x`, `t.scale ~= p.scale`. A literal on the
# right (`~= nil`, `~= 0`, `~= ""`) is a plain test, not a dirty check.
CACHE_CMP = re.compile(r'\b([a-z]\w*)\.([a-z]\w*)\s*~=\s*(?!(?:nil|true|false)\b)([A-Za-z_][\w.]*)')


# Comments and strings, found in one pass so a `--` inside a string or a quote inside a comment fools neither.
LEXEMES = re.compile(r'--\[(=*)\[.*?\]\1\]|--[^\n]*|\[(=*)\[.*?\]\2\]|"(?:\\.|[^"\\\n])*"|\'(?:\\.|[^\'\\\n])*\'', re.S)
# A string that is just a constant's name, such as an event's, stays readable in the code: it is what registers it.
CONSTANT = re.compile(r'[A-Z][A-Z0-9_]*')
NOT_BREAK = re.compile(r'[^\n]')


def blank(text):
    """(code, bare): code has comments turned to spaces and strings to "???" ("" stays ""), except a constant's name;
    bare has only the comments gone. Both keep every character's place, so offsets and line numbers agree."""
    code, bare, at = [], [], 0
    for m in LEXEMES.finditer(text):
        piece = m.group(0)
        code.append(text[at:m.start()])
        bare.append(text[at:m.start()])
        at = m.end()
        if piece.startswith('--'):
            spaces = NOT_BREAK.sub(' ', piece)
            code.append(spaces)
            bare.append(spaces)
            continue
        bare.append(piece)
        if piece[0] in '"\'' and CONSTANT.fullmatch(piece[1:-1]):
            code.append(piece)
        else:
            code.append('"' + NOT_BREAK.sub('?', piece[1:-1]) + '"')
    code.append(text[at:])
    bare.append(text[at:])
    return ''.join(code), ''.join(bare)


BLOCK_WORDS = re.compile(r'\b(function|if|do|repeat|end|until|elseif|else)\b')


def block_end(code, start, branch=False):
    """Where the block open just before `start` closes: its `end` (or `until`), or with branch, an `else`/`elseif`
    of its own too. `for` and `while` open with their `do`."""
    depth = 1
    for m in BLOCK_WORDS.finditer(code, start):
        word = m.group(1)
        if word in ('function', 'if', 'do', 'repeat'):
            depth += 1
        elif word in ('end', 'until'):
            depth -= 1
            if depth == 0:
                return m.start()
        elif depth == 1 and branch:
            return m.start()
    return len(code)


# Where a file declares each of its own functions: `local function F`, `local F = function`, and the bare
# `local F` that forward-declares one. Lua binds names when it compiles, so a call written above the declaration
# reads a global that does not exist, whatever order things run in.
# Only file-level ones: an indented `local` belongs to a block of its own, where a name above it can be another.
LOCAL_FUNC = re.compile(r'^local[ \t]+function[ \t]+([A-Za-z_]\w*)', re.M)
LOCAL_ASSIGNED_FUNC = re.compile(r'^local[ \t]+([A-Za-z_]\w*)[ \t]*=[ \t]*function\b', re.M)
# A file-wide local of any kind: a message, a table, a number, or several at once. Reading one above its `local`
# reads a global that does not exist: `Sale:TellOnce(JUNK_HIDDEN)` read above its `local` passes nil.
LOCAL_VALUE = re.compile(r'^local[ \t]+([A-Za-z_][\w, \t]*?)[ \t]*=[ \t]*(?!function\b)(\S.*)$', re.M)
LOCAL_FORWARD = re.compile(r'^local[ \t]+([A-Za-z_]\w*(?:[ \t]*,[ \t]*[A-Za-z_]\w*)*)[ \t]*$', re.M)
# `function F(` or `F = function(` at column zero fills in a name a bare `local F` declared earlier.
TOP_FUNC = re.compile(r'^[ \t]*(?:function[ \t]+([A-Za-z_]\w*)[ \t]*\(|([A-Za-z_]\w*)[ \t]*=[ \t]*function\b)', re.M)
STRINGS = re.compile(r'"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'|\[\[.*?\]\]')
# `string.format`, `C_Timer.After`, `GetTime`: a name or a path, which a local only keeps a copy of.
GLOBAL_PATH = re.compile(r'([A-Za-z_]\w*)(?:[ \t]*\.[ \t]*[A-Za-z_]\w*)*[ \t]*;?')
LUA_KEYWORDS = frozenset('and break do else elseif end false for function goto if in local nil not or repeat return '
                         'then true until while'.split())
TOKEN = re.compile(r'"[^"\n]*"|\'[^\'\n]*\'|0[xX][0-9A-Fa-f.]+(?:[pP][+-]?\d+)?|\d[\d.]*(?:[eE][+-]?\d+)?|'
                   r'[A-Za-z_]\w*|\.\.\.|\.\.|[=~<>]=|::|\S')
NAME = re.compile(r'[A-Za-z_]\w*')


def line_of(breaks, pos):
    return bisect.bisect_right(breaks, pos) + 1


def check_local_before_declared(name, code, breaks):
    """One of the file's own locals read above the line that declares it."""
    declared_at = {}
    values = []
    for pattern in (LOCAL_FUNC, LOCAL_ASSIGNED_FUNC):
        for m in pattern.finditer(code):
            declared_at.setdefault(m.group(1), []).append(line_of(breaks, m.start()))
    for m in LOCAL_VALUE.finditer(code):
        at = line_of(breaks, m.start())
        names = [w.strip() for w in m.group(1).split(',')]
        rhs = split_top_level(m.group(2))
        for i, word in enumerate(names):
            if word:
                declared_at.setdefault(word, []).append(at)
                values.append((word, at, rhs[i] if i < len(rhs) else None))
    forwards = []
    for m in LOCAL_FORWARD.finditer(code):
        at = line_of(breaks, m.start())
        for word in (w.strip() for w in m.group(1).split(',')):
            declared_at.setdefault(word, []).append(at)
            forwards.append((word, at))

    first = {}

    def note(word, at):
        if word not in first or at < first[word]:
            first[word] = at

    for pattern in (LOCAL_FUNC, LOCAL_ASSIGNED_FUNC):
        for m in pattern.finditer(code):
            note(m.group(1), line_of(breaks, m.start()))
    for word, at, value in values:
        if value is not None:
            # `local format = string.format` or `local GetTime = GetTime` keeps a copy of something the game already
            # has, so the lines above read the same thing under its global name. A path from one of the file's own
            # locals (`local Count = ns.Count`) is no such copy: above it, Count is a global nobody made.
            path = GLOBAL_PATH.fullmatch(value)
            if (path and path.group(1) not in LUA_KEYWORDS
                    and not any(line < at for line in declared_at.get(path.group(1), ()))):
                continue
            # `local Saved = Saved or {}` reads the global of the same name too.
            if re.search(rf'(?<![.:\w]){re.escape(word)}\b', value):
                continue
        note(word, at)
    # `local F` … `function F()` is a function of this file too, filled in further down.
    filled = {m.group(1) or m.group(2) for m in TOP_FUNC.finditer(code)}
    declared = set(first) | filled
    for word, at in forwards:
        if word in declared:
            note(word, at)
    if not first:
        return

    # Walk the code's words once, keeping the blocks open at each point and the names each declares: a parameter, a
    # loop variable or a block's local of the same name is another thing, but only inside its own block.
    tokens = [(m.group(0), m.start()) for m in TOKEN.finditer(code)]
    count = len(tokens)
    stack = []  # [names, waiting for its `do`]
    pending, pending_block, pending_line = None, None, 0
    found = {}

    def read(word, at, line):
        if word in first and line < first[word] and word not in found and not any(word in b[0] for b in stack):
            found[word] = line

    def ident(word):
        return NAME.fullmatch(word) and word not in LUA_KEYWORDS

    i = 0
    while i < count:
        tok, pos = tokens[i]
        line = line_of(breaks, pos)
        # A block's `local` names count from its next line: on its own line, `local x = x` still means the outer x.
        if pending and line > pending_line:
            pending_block.update(pending)
            pending = None
        if tok == 'local':
            if i + 1 < count and tokens[i + 1][0] == 'function':
                if stack and i + 2 < count:
                    stack[-1][0].add(tokens[i + 2][0])
                i += 1
                continue
            names, j = [], i + 1
            while j < count and ident(tokens[j][0]):
                names.append(tokens[j][0])
                j += 1
                if j < count and tokens[j][0] == '<':
                    while j < count and tokens[j][0] != '>':
                        j += 1
                    j += 1
                if j < count and tokens[j][0] == ',':
                    j += 1
                else:
                    break
            if stack:
                pending, pending_block, pending_line = names, stack[-1][0], line
            i = j
            continue
        if tok == 'function':
            block = [set(), False]
            j = i + 1
            if j < count and ident(tokens[j][0]):
                k = j
                while k + 2 < count and tokens[k + 1][0] in ('.', ':') and NAME.fullmatch(tokens[k + 2][0]):
                    if tokens[k + 1][0] == ':':
                        block[0].add('self')
                    k += 2
                # `function Cfg.Load()` reads Cfg; a bare `function F()` only writes one.
                if k > j:
                    read(tokens[j][0], tokens[j][1], line)
                j = k + 1
            stack.append(block)
            if j < count and tokens[j][0] == '(':
                j += 1
                while j < count and tokens[j][0] != ')':
                    if ident(tokens[j][0]):
                        block[0].add(tokens[j][0])
                    j += 1
                j += 1
            i = j
            continue
        if tok == 'for':
            block = [set(), True]
            stack.append(block)
            j = i + 1
            while j < count and tokens[j][0] not in ('=', 'in'):
                if ident(tokens[j][0]):
                    block[0].add(tokens[j][0])
                j += 1
            i = j
            continue
        if tok == 'while':
            stack.append([set(), True])
        elif tok == 'do':
            if stack and stack[-1][1]:
                stack[-1][1] = False
            else:
                stack.append([set(), False])
        elif tok in ('if', 'repeat'):
            stack.append([set(), False])
        elif tok in ('elseif', 'else'):
            if stack:
                stack[-1][0] = set()
        elif tok in ('end', 'until'):
            if stack:
                stack.pop()
        elif tok in first:
            before = tokens[i - 1][0] if i else ''
            after = tokens[i + 1][0] if i + 1 < count else ''
            # Not a field (`t.Name`, `t:Name`), a label, or a name being given a value (`Name = 1`, `{ Name = 1 }`).
            if before not in ('.', ':', '::', 'goto') and after != '=':
                read(tok, pos, line)
        i += 1
    for word, lineno in sorted(found.items(), key=lambda item: item[1]):
        error(f'{name}:{lineno}: {word} is used above the `local` that declares it '
              f'(line {first[word]}), so it reads a global that does not exist', name)


# `local a, b = F and F(x)`: `and` and `or` give one value, so b is nil whatever F returns. For example
# `local first, surname = UnitName and UnitName("player")` loses every character's surname.
ASSIGNS = re.compile(r'^[ \t]*(?:local[ \t]+)?([A-Za-z_][\w.:, \t]*?)[ \t]*(?<![=~<>])=(?!=)[ \t]*(.+)$')
KEYWORDS = ('return', 'if', 'elseif', 'while', 'until', 'for', 'and', 'or', 'not', 'end', 'then', 'do')


def split_top_level(text):
    """The comma-separated parts of an expression list, ignoring commas inside brackets."""
    parts, depth, start = [], 0, 0
    for i, ch in enumerate(text):
        if ch in '([{':
            depth += 1
        elif ch in ')]}':
            depth -= 1
        elif ch == ',' and depth == 0:
            parts.append(text[start:i])
            start = i + 1
    parts.append(text[start:])
    return [part.strip() for part in parts]


def check_truncated_assignment(name, lines):
    """Two names taking from one `and`/`or`, which can only ever give the first of them a value."""
    for number, raw in enumerate(lines, 1):
        # Strings are blanked before the comment is cut: a "--" inside one would otherwise cut the line in half.
        code = STRINGS.sub('""', raw).split('--', 1)[0]
        found = ASSIGNS.match(code)
        if not found:
            continue
        names = split_top_level(found.group(1))
        values = split_top_level(found.group(2))
        if len(names) < 2 or len(values) != 1:
            continue
        if any(part.split('.')[0].split(':')[0].strip() in KEYWORDS for part in names):
            continue
        depth, truncating = 0, False
        for token in re.finditer(r'[()\[\]{}]|\b(?:and|or)\b', values[0]):
            text = token.group(0)
            if text in '([{':
                depth += 1
            elif text in ')]}':
                depth -= 1
            elif depth == 0:
                truncating = True
        if truncating:
            error(f'{name}:{number}: {names[1]} is always nil here: `and` and `or` give one value, so only '
                  f'{names[0]} is filled — test the function separately and call it on its own line', name)


# `X and nil or Y` is always Y, and `X and false or Y` is always Y or false: `and` gives nil/false, which `or` then
# throws away. Written for "nil when X, else Y", it silently drops the X case. It can span lines.
NIL_OR = re.compile(r'\band\s+(?:nil|false)\s+or\b')


def check_always_other_branch(name, code, breaks):
    """A test whose answer is thrown away: `X and nil or Y` gives Y whatever X is."""
    for m in NIL_OR.finditer(code):
        error(f'{name}:{line_of(breaks, m.start())}: this is always the `or` branch: `and nil`/`and false` gives '
              f'nothing for `or` to keep, so the test does nothing — use `if` or turn the test around', name)


# The game answers GetRealmName()/GetNormalizedRealmName() with an empty name until it knows the realm (right after
# login, and on a loading screen). Prices saved then go under a realm named "", where nothing looks
# again. Core's ns.RealmName is the one place allowed to ask without a test right there.
REALM_CALL = re.compile(r'\bGet(?:Normalized)?RealmName\s*\(')
# The name the call's answer is put in: the last `name =` before the call on its line.
REALM_INTO = re.compile(r'(?<![\w.:])([A-Za-z_][\w.]*)\s*=(?!=)')


def realm_tests(var):
    """Tests ruling out the empty name in var. `if not realm` doesn't count: the game never answers nil."""
    v = rf'(?<![\w.:]){re.escape(var)}(?![\w.:(\[])'
    return re.compile(rf'{v}\s*[=~]=\s*""|""\s*[=~]=\s*{v}|#\s*{v}\s*(?:[=~<>]=|[<>])\s*0\b|'
                      rf'\bns\.Text\s*\(\s*{v}\s*\)')


def check_realm_name_tested(name, code_lines):
    """A realm name used without the empty answer being ruled out within a few lines."""
    if name.endswith('Core.lua'):
        return
    for number, code in enumerate(code_lines, 1):
        for call in REALM_CALL.finditer(code):
            before = code[:call.start()]
            # ns.Text answers nil for an empty string, so a name read through it is ruled out already.
            if re.search(r'\bns\.Text\s*\(\s*$', before):
                continue
            into = list(REALM_INTO.finditer(before))
            if into:
                window = '\n'.join(code_lines[max(0, number - 4):number + 5])
                if realm_tests(into[-1].group(1)).search(window):
                    continue
            error(f'{name}:{number}: this realm name is used without ruling out the empty one the game gives before '
                  f'it knows the realm — test the name it is put in for "" here, or read it through ns.Text', name)


# `x and not ns.IsSecret(x)` (or `t.hp and IsSecret(t.hp)`, or the game's issecretvalue): testing a secret value
# for truth raises an error before the IsSecret after it is ever asked.
SECRET_AFTER = re.compile(r'(?<![\w.:])([A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*)\s*(?:~=\s*nil\s*)?and\s+(?:not\s+)?'
                          r'(?:[A-Za-z_]\w*\.)?(?:IsSecret|issecretvalue)\s*\(\s*\1\s*\)')
PLATE_CALL = re.compile(r'GetNamePlateForUnit\s*\(')
ON_HIDE = re.compile(r'(?:SetScript|HookScript)\s*\(\s*["\']OnHide["\']\s*,\s*function\b')


def plate_arg(code, start):
    """The unit handed to GetNamePlateForUnit: its first argument, read up to a comma or bracket of its own."""
    depth = 0
    for at in range(start, len(code)):
        letter = code[at]
        if letter in '([{':
            depth += 1
        elif letter in ')]}':
            if depth == 0:
                return code[start:at].strip()
            depth -= 1
        elif letter == ',' and depth == 0:
            return code[start:at].strip()
    return code[start:].strip()


def check_lua_file(name, text):
    """Static guards for known WoW/Lua pitfalls in one addon Lua file."""
    code, bare = blank(text)
    breaks = [m.start() for m in re.finditer('\n', code)]
    code_lines, bare_lines = code.split('\n'), bare.split('\n')
    lines = text.splitlines()
    check_local_before_declared(name, code, breaks)
    check_truncated_assignment(name, lines)
    check_always_other_branch(name, code, breaks)
    check_realm_name_tested(name, code_lines)
    created = set(re.findall(r'\blocal\s+([A-Za-z_]\w*)\s*=\s*HST:NewFeature\(', text))
    if created:
        listened = set(re.findall(r'\b(?:ns\.)?Listen\(\s*([A-Za-z_]\w*)\s*,', text))
        for var in sorted(created - listened):
            if re.search(rf'\bfunction\s+{var}:On(?:Un)?listen\b', text) and not re.search(rf'\bSale:Listen\(\s*{var}\s*\)', text):
                error(f'{name}: {var}:OnListen/OnUnlisten defined without ns.Listen({var}, ...) — use OnEnable/OnDisable or wire ns.Listen', name)
        for var in sorted(created):
            if re.search(rf'\bfunction\s+{var}:OnCommand\b', text) and not re.search(r'\bHST\.commands\b', text):
                error(f'{name}: {var}:OnCommand defined without registering HST.commands[...] (Core.lua will fall through to OpenSettings)', name)
        if re.search(r'\bfunction\s+\w+:ToggleWindow\b', text) and re.search(r'\blocal\s+function\s+BuildWindow\b', text):
            if not re.search(r'\bW\.Frame\s*\(', text):
                error(f'{name}: standalone window with ToggleWindow() must use W.Frame(...) from Settings/Widgets.lua (theme chrome, hidden-by-default, ESC close)', name)
    # A whole handler, however many lines it spans: tearing a window down on OnHide must ask IsShown() first.
    for m in ON_HIDE.finditer(bare):
        body = code[m.end():block_end(code, m.end())]
        if (':Close()' in body or 'CloseLoot()' in body) and 'IsShown()' not in body:
            error(f'{name}:{line_of(breaks, m.start())}: OnHide tearing down a window must guard `IsShown()` '
                  '(Alt+Z / cinematics)', name)
    line_starts = [0] + [at + 1 for at in breaks]
    for lineno, line in enumerate(lines, 1):
        # Strings are blanked (an event's name kept) and comments gone in code; bare keeps the strings.
        code_line = code_lines[lineno - 1] if lineno <= len(code_lines) else ''
        bare_line = bare_lines[lineno - 1] if lineno <= len(bare_lines) else ''
        s = code_line.strip()
        if re.search(r'\bCOMBAT_LOG_EVENT_UNFILTERED\b', code_line):
            error(f'{name}:{lineno}: COMBAT_LOG_EVENT_UNFILTERED is blocked on WoW Forever (use C_DeathRecap/UNIT_COMBAT/COMBAT_TEXT_UPDATE)', name)
        if 'UI-CheckBox-Check' in bare_line:
            error(f'{name}:{lineno}: use W.Checkbox / W.ART.."Check" instead of Blizzard UI-CheckBox-Check', name)
        m_sec = SECRET_AFTER.search(code_line)
        if m_sec:
            error(f'{name}:{lineno}: check `not IsSecret({m_sec.group(1)})` BEFORE testing `{m_sec.group(1)}` truthiness/nil', name)
        for call in PLATE_CALL.finditer(code_line):
            arg = plate_arg(code_line, call.end())
            # The game raises a Lua error for party<n>/raid<n> and for any compound token (party1target,
            # boss1targetpet), so the unit has to be a token written out here, or one ns.PlateUnit vouched for
            # either in place or on one of the lines just above.
            if not arg or arg.startswith('"') or arg.startswith("'") or 'PlateUnit' in arg:
                continue
            above = '\n'.join(code_lines[max(0, lineno - 5):lineno])
            if not re.search(rf'\b{re.escape(arg)}\s*=.*PlateUnit\(', above):
                error(f'{name}:{lineno}: pass ns.PlateUnit({arg}) to C_NamePlate.GetNamePlateForUnit — the game '
                      'errors on party<n>/raid<n> and compound unit tokens', name)
        if '^%s*(.-)%s*$' in bare_line:
            error(f'{name}:{lineno}: use ns.Trim() instead of "^%s*(.-)%s*$" (backtracks quadratically on spaces)',
                  name)
        if 'CalculateTotalNumberOfFreeBagSlots' in code_line:
            error(f'{name}:{lineno}: use ns.FreeRegularBagSlots() instead of CalculateTotalNumberOfFreeBagSlots '
                  '(which includes specialty bags)', name)
        if 'C_Macro.' in code_line and 'C_Macro and' not in code_line:
            ctx = ' '.join(code_lines[max(0, lineno - 3):lineno])
            if 'if C_Macro' not in ctx and 'not C_Macro' not in ctx:
                error(f'{name}:{lineno}: guard optional C_Macro with `C_Macro and C_Macro.*`', name)
        if s.startswith('if ') and s.endswith(' then') and '~=' in s and ' return' not in s:
            # The branch only: from the line after the `if` to its own `else`, `elseif` or `end`.
            start = line_starts[lineno] if lineno < len(line_starts) else len(code)
            block = code[start:block_end(code, start, branch=True)]
            for obj, field, new in CACHE_CMP.findall(s):
                if obj in CACHE_SKIP_OBJ or field in CACHE_SKIP_FIELD:
                    continue
                # `local before = r.ends` … `if r.ends ~= before`: a field compared with its own earlier value asks
                # whether it changed, which is not a cache waiting for an update.
                if re.search(rf'\b{re.escape(new)}\s*=\s*{obj}\.{field}\b',
                             '\n'.join(code_lines[max(0, lineno - 11):lineno - 1])):
                    continue
                # Only a real assignment updates the cache: `t.x == y` inside the branch is another comparison.
                assigns = rf'\s*(?:,\s*[\w.]+\s*)*=(?!=)'
                if (re.search(rf'\b{obj}\.\w+{assigns}', block)
                        and not re.search(rf'\b{obj}\.{field}{assigns}', block)):
                    error(f'{name}:{lineno}: dirty-check `{obj}.{field} ~=` is never updated in its branch', name)


def check_lua_guards(addon):
    """Static guards for known WoW/Lua pitfalls across addon Lua files (outside Libs)."""
    for path in sorted(addon.rglob('*.lua')):
        inside = path.relative_to(addon)
        if inside.parts[0] == 'Libs':
            continue
        check_lua_file(path.relative_to(PROJECT).as_posix(), path.read_text(encoding="utf-8-sig"))


def main():
    check_lua_guards(ADDON)
    try:
        loaded = set(toc_files(ADDON))
    except AssertionError as missing:
        loaded = None
        error(str(missing), 'HastesSuperTweaks/HastesSuperTweaks.toc')
    if loaded is not None:
        # The packager ships the whole folder: a Lua file the TOC leaves out is in every release and never loads, and
        # a file the installer leaves out is in releases but missing from local installs.
        installed = set(install.required_files(ADDON))
        for path in sorted(p for p in ADDON.rglob('*') if p.is_file()):
            inside = path.relative_to(ADDON)
            name = path.relative_to(PROJECT).as_posix()
            if path.suffix.lower() == '.lua' and inside.parts[0] != 'Libs' and path not in loaded:
                error(f'{name} is not in the TOC, so the game never loads it', name)
            elif inside not in installed:
                error(f'tools/install.py does not install {name}: add it to required_files', name)

    notes = changelog.load_notes()
    seen = set()
    for i, entry in enumerate(notes):
        version, date = entry.get('version', ''), entry.get('date', '')
        if not VERSION.match(version):
            error(f'Patch notes entry {i + 1}: version "{version}" isn\'t x.y.z', NOTES)
        if not re.match(r'^\d{4}-\d{2}-\d{2}$', date):
            error(f'Patch notes {version}: date "{date}" isn\'t YYYY-MM-DD', NOTES)
        if version in seen:
            error(f'Patch notes list {version} twice', NOTES)
        seen.add(version)
    numbers = [tuple(map(int, VERSION.match(e['version']).groups())) for e in notes if VERSION.match(e['version'])]
    if numbers != sorted(numbers, reverse=True):
        error('Patch notes must be newest first', NOTES)

    version = toc_version(TOC.read_text(encoding='utf-8-sig'))
    newest = notes[0]['version'] if notes else None
    if not version:
        error('The TOC has no ## Version', 'HastesSuperTweaks/HastesSuperTweaks.toc')
    elif version.split('-')[0] != newest:
        error(f'The TOC\'s version {version} isn\'t the newest patch notes entry ({newest})',
              'HastesSuperTweaks/HastesSuperTweaks.toc')

    if not changelog.is_current(notes):
        error('CHANGELOG.md is out of date with PatchNotes.lua: run python tools/changelog.py', 'CHANGELOG.md')

    tag = arg('--tag')
    if tag and tag != f'v{version}':
        error(f'Tag {tag} doesn\'t match the TOC\'s version {version}: the tag must be v{version}')

    base = arg('--base')
    if base:
        def at_base(path):
            return subprocess.run(['git', 'show', f'{base}:{path}'], cwd=PROJECT, capture_output=True, text=True,
                                  encoding='utf-8', check=True).stdout
        old = changelog.load_notes(at_base(NOTES).lstrip('\ufeff'))
        if '--release' in sys.argv:
            # A release adds one entry on top (or keeps reworking its own, between betas of the same version); every
            # shipped entry below stays, in order, with its version and date.
            shipped = [e for e in old if not notes or e['version'] != notes[0]['version']]
            added = len(notes) - len(shipped)
            kept = notes[added:] if added >= 0 else []
            if added != 1 or [(e['version'], e['date']) for e in kept] != [(e['version'], e['date']) for e in shipped]:
                error('A release adds one patch notes entry on top and keeps every shipped entry below it, in order, '
                      'with its version and date', NOTES)
            else:
                for before, after in zip(shipped, kept):
                    if before != after:
                        print(f'::warning file={NOTES}::The shipped patch notes for {before["version"]} were edited; '
                              'make sure that was meant (only to correct mistakes)')
        else:
            later = 'describe the change for players in the pull request instead (see CONTRIBUTING.md)'
            if old != notes:
                if '--notes-fix' in sys.argv:
                    print(f'::warning file={NOTES}::Shipped patch notes were edited; allowed with the patch-notes-fix '
                          'label (only to correct mistakes)')
                else:
                    error(f'Patch notes entries are written at release time; {later}', NOTES)
            if toc_version(at_base('HastesSuperTweaks/HastesSuperTweaks.toc')) != version:
                error('The TOC\'s ## Version is set at release time; leave it as it is (see CONTRIBUTING.md)',
                      'HastesSuperTweaks/HastesSuperTweaks.toc')

    if errors:
        sys.exit(f'{len(errors)} problem(s) found')
    print(f'All checks passed (version {version}).')


if __name__ == '__main__':
    main()
