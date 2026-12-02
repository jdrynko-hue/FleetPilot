#!/usr/bin/env python3
"""Prepare or start a fresh, unlinked local Supabase for all Flotaryx markets."""
import argparse
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import tomllib

from generate_market_registry import ROOT, read_config, market_sql, demo_sql

CLI_VERSION = '2.120.0'
MANIFEST = ROOT / 'supabase/local/stage0-migrations.tsv'


def prepare(output):
    config = read_config()
    for name, expected in {'markets.sql': market_sql(config), 'demo.sql': demo_sql()}.items():
        if (ROOT / 'supabase/market_staging' / name).read_text(encoding='utf-8') != expected:
            raise ValueError(f'Out-of-date market migration: {name}')
    sources = []
    previous = ''
    for line in MANIFEST.read_text(encoding='utf-8').splitlines():
        if not line or line.startswith('#'):
            continue
        name, path = line.split('\t')
        stamp = name.split('_', 1)[0]
        if not re.fullmatch(r'\d{14}_[a-zA-Z0-9_]+\.sql', name) or stamp <= previous:
            raise ValueError(f'Invalid local migration order: {name}')
        source = (ROOT / path).resolve(strict=True)
        if not source.is_relative_to(ROOT) or not source.is_file():
            raise ValueError(f'Invalid migration source: {path}')
        sources.append((name, source))
        previous = stamp
    if output is None:
        output = Path(tempfile.mkdtemp(prefix='flotaryx-stage0-'))
    else:
        output = output.absolute()
        if output.resolve() != output or output.is_relative_to(ROOT):
            raise ValueError('Use a new, non-symlink output directory outside the checkout')
        output.mkdir(mode=0o700, parents=True)
    destination = output / 'supabase/migrations'
    destination.mkdir(parents=True)
    for name, source in sources:
        shutil.copyfile(source, destination / name)
    return output, len(sources)


def disable_email_confirmation(config):
    header = re.search(r'^\[auth\.email\][^\n]*\n', config, flags=re.MULTILINE)
    if header is None:
        raise ValueError('Missing disposable Auth email section')
    remainder = config[header.end():]
    next_section = re.search(r'^\[', remainder, flags=re.MULTILINE)
    end = next_section.start() if next_section else len(remainder)
    email, count = re.subn(
        r'^(enable_confirmations[ \t]*=[ \t]*)(true|false)([ \t]*(?:#[^\n]*)?)$',
        r'\g<1>false\3', remainder[:end], flags=re.MULTILINE,
    )
    updated = config[:header.end()] + email + remainder[end:]
    if count != 1 or tomllib.loads(updated)['auth']['email']['enable_confirmations'] is not False:
        raise ValueError('Could not confirm the disposable Auth email configuration')
    return updated


def enable_disposable_totp(config):
    header = re.search(r'^\[auth\.mfa\.totp\][^\n]*\n', config, flags=re.MULTILINE)
    if header is None:
        updated = config.rstrip() + '\n\n[auth.mfa.totp]\nenroll_enabled = true\nverify_enabled = true\n'
    else:
        remainder = config[header.end():]
        next_section = re.search(r'^\[', remainder, flags=re.MULTILINE)
        end = next_section.start() if next_section else len(remainder)
        section = remainder[:end]
        for key in ('enroll_enabled', 'verify_enabled'):
            section, count = re.subn(
                rf'^{key}[ \t]*=[ \t]*(?:true|false)[^\n]*$',
                f'{key} = true', section, flags=re.MULTILINE,
            )
            if count == 0:
                section = f'{key} = true\n' + section
        updated = config[:header.end()] + section + remainder[end:]
    totp = tomllib.loads(updated)['auth']['mfa']['totp']
    if totp.get('enroll_enabled') is not True or totp.get('verify_enabled') is not True:
        raise ValueError('Could not enable TOTP on the disposable Auth service')
    return updated


def start(output):
    supabase = shutil.which('supabase')
    docker = shutil.which('docker')
    if supabase is None or docker is None:
        raise ValueError(f'Start requires Supabase CLI {CLI_VERSION} and Docker')
    version = subprocess.check_output([supabase, '--version'], text=True).strip()
    if version != CLI_VERSION:
        raise ValueError(f'Expected Supabase CLI {CLI_VERSION}, got {version}')
    subprocess.run([supabase, 'init', '--yes'], cwd=output, check=True)
    config_path = output / 'supabase/config.toml'
    config = disable_email_confirmation(config_path.read_text(encoding='utf-8'))
    config_path.write_text(enable_disposable_totp(config), encoding='utf-8')
    subprocess.run([supabase, 'start', '-x', 'studio,analytics,imgproxy'], cwd=output, check=True,
                   stdout=subprocess.DEVNULL)
    print('Local Supabase is running at http://127.0.0.1:54321.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, help='new isolated project directory')
    parser.add_argument('--prepare-only', action='store_true', help='prepare the SQL without Docker')
    args = parser.parse_args()
    try:
        path, count = prepare(args.output)
        print(f'Prepared {count} ordered migrations in {path}', flush=True)
        if not args.prepare_only:
            start(path)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f'FAIL: {error}\n')


if __name__ == '__main__':
    main()
