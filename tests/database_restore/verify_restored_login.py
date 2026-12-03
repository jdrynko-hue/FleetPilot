"""Sign a synthetic Fleet owner in to GoTrue bound to the disposable restored DB."""

import base64
import json
import os
from pathlib import Path
import re
import secrets
import subprocess
import sys
import tempfile
import time
from urllib.error import URLError
from urllib.parse import urlsplit, urlunsplit
from uuid import UUID

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from fleet_owner_mfa_auth import call, totp

SOURCE_AUTH = 'supabase_auth_flotaryx-stage0'
SOURCE_DB = 'supabase_db_flotaryx-stage0'
RESTORED_DB = 'flotaryx_restore_rehearsal'


def docker(*args):
    return subprocess.check_output(['docker', *args], text=True).strip()


def session_is_verified(database, session_id):
    return docker(
        'exec', SOURCE_DB, 'psql', '-XqAt', '-v', 'ON_ERROR_STOP=1',
        '-U', 'postgres', '-d', database, '-c',
        "SELECT EXISTS (SELECT FROM auth.sessions "
        f"WHERE id = '{session_id}' AND aal = 'aal2')",
    ) == 't'


def auth_claims(token):
    payload = token.split('.')[1]
    return json.loads(base64.urlsafe_b64decode(payload + '=' * (-len(payload) % 4)))


def main():
    if os.environ.get('GITHUB_ACTIONS') != 'true':
        raise RuntimeError('Restored login requires the disposable GitHub Actions fixture')
    scratch = Path(os.environ['RUNNER_TEMP']).resolve()
    fixture = Path(os.environ['FLOTARYX_DISPOSABLE_AUDIT_UI_FIXTURE']).resolve()
    if not fixture.is_relative_to(scratch):
        raise RuntimeError('Expected synthetic credentials in the runner temporary directory')
    data = json.loads(fixture.read_text(encoding='utf-8'))

    source_auth, source_db = json.loads(docker('inspect', SOURCE_AUTH, SOURCE_DB))
    if not re.fullmatch(r'(?:public\.ecr\.aws/)?supabase/(?:gotrue|auth):v2\.[\d.]+',
                        source_auth['Config']['Image']):
        raise RuntimeError('Unexpected local Auth image')
    auth_nets = source_auth['NetworkSettings']['Networks']
    db_nets = source_db['NetworkSettings']['Networks']
    [network] = auth_nets.keys() & db_nets.keys()
    db_endpoint = db_nets[network]
    local_hosts = {SOURCE_DB, db_endpoint['IPAddress'], *(db_endpoint.get('Aliases') or [])}
    config = dict(item.split('=', 1) for item in source_auth['Config']['Env'])
    uri = urlsplit(config.get('GOTRUE_DB_DATABASE_URL') or config.get('DATABASE_URL', ''))
    if (uri.scheme not in {'postgres', 'postgresql'} or uri.hostname not in local_hosts
            or uri.port != 5432 or uri.path != '/postgres'):
        raise RuntimeError('Expected the standard disposable Auth database connection')

    settings = {
        name: value for name, value in config.items()
        if name.startswith(('GOTRUE_DB_', 'GOTRUE_SECURITY_DB_'))
    }
    settings.update({
        'API_EXTERNAL_URL': 'http://127.0.0.1:9999',
        'GOTRUE_API_HOST': '0.0.0.0',
        'GOTRUE_API_PORT': '9999',
        'GOTRUE_DB_DRIVER': 'postgres',
        'GOTRUE_DB_DATABASE_URL': urlunsplit(uri._replace(path='/' + RESTORED_DB)),
        'GOTRUE_SITE_URL': 'http://127.0.0.1:9999',
        'GOTRUE_EXTERNAL_EMAIL_ENABLED': 'true',
        'GOTRUE_DISABLE_SIGNUP': 'true',
        'GOTRUE_JWT_SECRET': secrets.token_urlsafe(48),
        'GOTRUE_JWT_AUD': 'authenticated',
        'GOTRUE_JWT_DEFAULT_GROUP_NAME': 'authenticated',
        'GOTRUE_MFA_TOTP_VERIFY_ENABLED': 'true',
    })
    if any('\n' in value or '\r' in value for value in settings.values()):
        raise RuntimeError('Invalid disposable Auth configuration')
    with tempfile.NamedTemporaryFile(mode='w', dir=scratch, encoding='utf-8') as env_file:
        for name, value in settings.items():
            env_file.write(f'{name}={value}\n')
        env_file.flush()
        container = docker(
            'run', '--detach', '--pull', 'never', '--network', network,
            '--publish', '127.0.0.1::9999', '--env-file', env_file.name, source_auth['Image'],
        )

    try:
        address = docker('port', container, '9999/tcp')
        if not re.fullmatch(r'127\.0\.0\.1:\d+', address):
            raise RuntimeError('Restored Auth must bind to loopback')
        api = 'http://' + address
        for _ in range(60):
            try:
                call(api, '', '/health')
            except (URLError, ConnectionError):
                if docker('inspect', '--format', '{{.State.Running}}', container) != 'true':
                    raise RuntimeError('The restored Auth process exited during startup') from None
                time.sleep(0.5)
            else:
                break
        else:
            raise RuntimeError('The restored local Auth service did not become healthy')

        password = call(api, '', '/token?grant_type=password', {
            'email': data['email'], 'password': data['password'],
        })['access_token']
        assert auth_claims(password)['aal'] == 'aal1'
        factors = call(api, '', '/user', token=password)['factors']
        [factor] = [row for row in factors
                    if row['status'] == 'verified' and row['factor_type'] == 'totp']
        factor_path = '/factors/' + str(UUID(factor['id']))
        challenge = call(api, '', factor_path + '/challenge', {}, password)
        remaining = data['earliest_code_time'] - time.time()
        if remaining > 0:
            time.sleep(remaining + 0.25)
        verified = call(api, '', factor_path + '/verify', {
            'challenge_id': challenge['id'], 'code': totp(data['totp']),
        }, password)['access_token']
        claims = auth_claims(verified)
        session = UUID(claims['session_id'])
        assert claims['aal'] == 'aal2'
        assert session_is_verified(RESTORED_DB, session)
        assert not session_is_verified('postgres', session)
        print('PASS: new password and TOTP login created an AAL2 session only in the restored database.')
    finally:
        subprocess.run(['docker', 'rm', '--force', container], check=True,
                       stdout=subprocess.DEVNULL)


if __name__ == '__main__':
    main()
