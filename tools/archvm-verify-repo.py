#!/usr/bin/env python3
"""Verify ArchVM's signed repository and optional image manifests offline."""
import argparse
import concurrent.futures
import hashlib
import pathlib
import subprocess
import tarfile
import tempfile

FPR = '62A016723CDBE150278B7E1BD3F268C54320B4EB'


def check(condition, detail):
    if not condition:
        raise ValueError(detail)


def verify(ring, path):
    result = subprocess.run(['gpgv', '--keyring', str(ring), '--status-fd', '1',
                             str(path) + '.sig', str(path)], capture_output=True, text=True)
    fingerprints = [s.split()[-1] for s in result.stdout.splitlines()
                    if s.startswith('[GNUPG:] VALIDSIG ')]
    check(result.returncode == 0 and fingerprints == [FPR], f'{path}: {result.stderr}')


def read_db(db):
    pkgs = {}
    with subprocess.Popen(['zstd', '-dc', str(db.resolve())], stdout=subprocess.PIPE) as proc:
        with tarfile.open(fileobj=proc.stdout, mode='r|') as arc:
            for member in arc:
                if not member.name.endswith('/desc'):
                    continue
                lines = arc.extractfile(member).read().decode().splitlines()
                def field(name):
                    return lines[lines.index('%' + name + '%') + 1]
                name, filename = field('NAME'), field('FILENAME')
                check(name not in pkgs, f'duplicate name: {name}')
                check(pathlib.Path(filename).name == filename and filename.endswith('.pkg.tar.zst'),
                      f'invalid filename: {filename}')
                pkgs[name] = (filename, field('VERSION'), field('SHA256SUM'))
        check(proc.wait() == 0 and pkgs, 'cannot decode database')
    return pkgs


def main():
    parse = argparse.ArgumentParser(description=__doc__)
    parse.add_argument('directory', type=pathlib.Path)
    parse.add_argument('key', type=pathlib.Path)
    parse.add_argument('manifests', nargs='*', type=pathlib.Path)
    args = parse.parse_args()
    root = args.directory.resolve()
    with tempfile.TemporaryDirectory() as home:
        ring = pathlib.Path(home) / 'repo.gpg'
        subprocess.run(['gpg', '--homedir', home, '--batch', '--dearmor', '-o', str(ring),
                        str(args.key)], check=True)
        db = root / 'hardarch.db'
        verify(ring, db)
        verify(ring, root / 'hardarch.files')
        pkgs = read_db(db)
        check(pkgs == read_db(root / 'hardarch.files'), 'database and file index differ')
        files = {p.name for p in root.glob('*.pkg.tar.zst')}
        check(len(files) == len(pkgs) and files == {p[0] for p in pkgs.values()},
              'archives do not match database')
        print(f'Validated database and files index against {FPR}, {len(pkgs)} entries', flush=True)

        def check_pkg(record):
            filename, _, expected = record
            path = root / filename
            verify(ring, path)
            digest = hashlib.sha256()
            with path.open('rb') as src:
                for block in iter(lambda: src.read(1048576), b''):
                    digest.update(block)
            check(digest.hexdigest() == expected, f'{filename}: SHA256 mismatch')

        with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:
            list(pool.map(check_pkg, pkgs.values()))
        print(f'PASS {len(files)} archive signatures and SHA256 digests')
        for manifest in args.manifests:
            names = set()
            for row in manifest.read_text().splitlines():
                name, version = row.split()
                check(name not in names and name in pkgs and pkgs[name][1] == version,
                      f'{manifest}: inconsistent {row}')
                names.add(name)
            check(names, f'{manifest}: empty')
            print(f'PASS {manifest.name}: {len(names)} matching versions')


if __name__ == '__main__':
    main()
