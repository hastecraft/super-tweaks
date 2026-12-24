"""Runs what CI runs on a pull request, locally and in one go:

- luacheck (https://github.com/lunarmodules/luacheck): the one installed, or else CI's container image when Docker
  is running; CI runs it either way;
- tools/check.py against the base branch (as a release, on a release/* branch);
- the bench for this checkout and for the base branch, and their comparison (tools/bench_compare.py).

The base is where this branch left REF (origin/master unless --base names another). Its bench result is kept in .cache
(ignored by git) and reused until the base, the bench or its mocks change. Nothing else is written to the checkout.

Usage: python tools/verify.py [--base REF]
"""
from importlib.metadata import version
from pathlib import Path
import hashlib
import io
import os
import shutil
import subprocess
import sys
import tarfile
import tempfile

PROJECT = Path(__file__).resolve().parent.parent
# luacheck 1.2.0, the image CI pins (.github/workflows/ci.yml): keep the two the same.
LUACHECK_IMAGE = ('ghcr.io/lunarmodules/luacheck'
                  '@sha256:46601a794d24e86dda2a94d957cfba6a451db7c0f4f61f8abe04c4fcd5184e0f')
TOOLS = PROJECT / 'tools'
BASES = PROJECT / '.cache' / 'verify'


def git(*args, binary=False):
    result = subprocess.run(['git', *args], cwd=PROJECT, capture_output=True, check=True)
    return result.stdout if binary else result.stdout.decode('utf-8').strip()


def tool(name, *args, env=None, out=None):
    """Runs one of the tools; its output goes to `out` (a file) or the console. Returns its exit code."""
    command = [sys.executable, str(TOOLS / name), *args]
    if out is None:
        return subprocess.run(command, cwd=PROJECT, env=env).returncode
    with open(out, 'wb') as file:
        return subprocess.run(command, cwd=PROJECT, env=env, stdout=file).returncode


def base_result(base):
    """Where the bench result of this base is kept: its name covers all that the result depends on."""
    key = hashlib.sha256(f'{base} {sys.version} {version("lupa")}'.encode())
    mocks = (p for p in (TOOLS / 'mockgame').iterdir() if p.suffix in ('.py', '.lua'))
    for path in [TOOLS / 'bench.py', *sorted(mocks)]:
        key.update(path.name.encode() + path.read_bytes())
    return BASES / f'{key.hexdigest()[:16]}.json'


def main():
    ref = sys.argv[sys.argv.index('--base') + 1] if '--base' in sys.argv else 'origin/master'
    base = git('merge-base', ref, 'HEAD')
    branch = git('rev-parse', '--abbrev-ref', 'HEAD')
    failed = []

    print(f'== luacheck (base {ref} at {base[:7]})', flush=True)
    luacheck, docker = shutil.which('luacheck'), shutil.which('docker')
    if luacheck:
        # Only the addon's folder, as CI and the Docker path below check it: a working checkout holds backups (old
        # copies with their own libraries) that a fresh clone doesn't, and those would fail the run for nothing.
        if subprocess.run([luacheck, '--no-cache', 'HastesSuperTweaks', '--formatter', 'plain'],
                          cwd=PROJECT).returncode != 0:
            failed.append('luacheck')
    elif docker and subprocess.run([docker, 'info'], capture_output=True).returncode == 0:
        # As CI runs it (.github/workflows/ci.yml): the same image, reading the checkout, with no network. Only the
        # addon's folder: a working checkout holds backups and builds a fresh clone doesn't.
        run = subprocess.run([docker, 'run', '--rm', '--network', 'none', '-v', f'{PROJECT}:/data:ro', '--entrypoint',
                              'sh', LUACHECK_IMAGE, '-c',
                              'test -f .luacheckrc && exec luacheck --no-cache HastesSuperTweaks --formatter plain'])
        if run.returncode != 0:
            failed.append('luacheck')
    else:
        print('luacheck is not installed and Docker is not running, so it was skipped; CI runs it.')

    print('== tools/check.py', flush=True)
    flags = ['--release'] if branch.startswith('release/') else []
    if tool('check.py', '--base', base, *flags) != 0:
        failed.append('check.py')

    print('== bench (this checkout, then the base)', flush=True)
    with tempfile.TemporaryDirectory() as temp:
        temp = Path(temp)
        if tool('bench.py', '--json', out=temp / 'head.json') != 0:
            failed.append('bench.py')
        base_json, kept = temp / 'base.json', base_result(base)
        if kept.exists():
            base_json = kept
        else:
            with tarfile.open(fileobj=io.BytesIO(git('archive', base, 'HastesSuperTweaks', binary=True))) as archive:
                archive.extractall(temp / 'base', filter='data')
            # Both sides run this checkout's bench, mocks and scenarios, as CI does; only the addon differs.
            if tool('bench.py', '--json', env={**os.environ, 'HST_ROOT': str(temp / 'base')}, out=base_json) != 0:
                print('Some scenarios failed on the base; they are compared as new.')
            else:
                shutil.rmtree(BASES, ignore_errors=True)
                BASES.mkdir(parents=True)
                shutil.copy(base_json, kept.with_suffix('.tmp'))
                kept.with_suffix('.tmp').replace(kept)
        if tool('bench_compare.py', str(base_json), str(temp / 'head.json'), out=temp / 'report.md') != 0:
            failed.append('the bench comparison (a major regression)')
        sys.stdout.flush()
        sys.stdout.buffer.write((temp / 'report.md').read_bytes())
        sys.stdout.buffer.flush()

    if failed:
        sys.exit('\nFailed: ' + ', '.join(failed))
    print('\nAll passed.')


if __name__ == '__main__':
    main()
