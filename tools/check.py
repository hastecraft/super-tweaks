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


CACHE_CMP = re.compile(r'\b([a-z]\w*)\.([a-z]\w*)\s*~=\s*[\w\.]+')
CACHE_SKIP_OBJ = {'p', 'self', 'db', 'info', 'item', 'row', 'entry', 'record', 'slot', 'saved', 'old', 'was', 'cur', 'job', 'theirs'}
CACHE_SKIP_FIELD = {'mode', 'state', 'kind', 'type', 'key', 'id', 'name', 'link', 'slot', 'index', 'count', 'size', 'width', 'height', 'map', 'faction', 'standing'}


def check_lua_guards(addon):
    """Static guards for known WoW/Lua pitfalls across addon Lua files (outside Libs)."""
    for path in sorted(addon.rglob('*.lua')):
        inside = path.relative_to(addon)
        if inside.parts[0] == 'Libs':
            continue
        name = path.relative_to(PROJECT).as_posix()
        lines = path.read_text(encoding='utf-8-sig').splitlines()
        for lineno, line in enumerate(lines, 1):
            code = line.split('--', 1)[0]
            s = code.strip()
            if '^%s*(.-)%s*$' in code:
                error(f'{name}:{lineno}: use ns.Trim() instead of "^%s*(.-)%s*$" (backtracks quadratically on spaces)',
                      name)
            if 'CalculateTotalNumberOfFreeBagSlots' in code:
                error(f'{name}:{lineno}: use ns.FreeRegularBagSlots() instead of CalculateTotalNumberOfFreeBagSlots '
                      '(which includes specialty bags)', name)
            if 'C_Macro.' in code and 'C_Macro and' not in code:
                ctx = ' '.join(lines[max(0, lineno - 3):lineno])
                if 'if C_Macro' not in ctx and 'not C_Macro' not in ctx:
                    error(f'{name}:{lineno}: guard optional C_Macro with `C_Macro and C_Macro.*`', name)
            if 'SetScript("OnHide"' in code and (':Close()' in code or 'CloseLoot()' in code):
                if 'IsShown()' not in code:
                    error(f'{name}:{lineno}: OnHide tearing down a window must guard `IsShown()` (Alt+Z / cinematics)', name)
            if s.startswith('if ') and s.endswith(' then') and '~=' in s and ' return' not in s:
                block = '\n'.join(lines[lineno:min(len(lines), lineno + 10)])
                for obj, field in CACHE_CMP.findall(s):
                    if obj in CACHE_SKIP_OBJ or field in CACHE_SKIP_FIELD:
                        continue
                    if re.search(rf'\b{obj}\.\w+\s*=', block) and not re.search(rf'\b{obj}\.{field}\b[^~=\n]*=', block):
                        error(f'{name}:{lineno}: dirty-check `{obj}.{field} ~=` is never updated in its branch', name)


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
