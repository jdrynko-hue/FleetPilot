"""Verify restored Fleet Auth and audit read using the disposable CI stack."""

import base64
from contextlib import contextmanager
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
from fleet_owner_mfa_auth import AuthRequestError, call, totp

SOURCE_AUTH = 'supabase_auth_flotaryx-stage0'
SOURCE_REST = 'supabase_rest_flotaryx-stage0'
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


def restored_database_uri(raw, local_hosts):
    uri = urlsplit(raw)
    if (uri.scheme not in {'postgres', 'postgresql'} or uri.hostname not in local_hosts
            or uri.port != 5432 or uri.path != '/postgres'):
        raise RuntimeError('Expected a standard disposable database connection')
    return urlunsplit(uri._replace(path='/' + RESTORED_DB))


@contextmanager
def running_service(service, settings, network, port, health_path, scratch):
    if any('\n' in value or '\r' in value for value in settings.values()):
        raise RuntimeError('Invalid disposable service configuration')
    with tempfile.NamedTemporaryFile(mode='w', dir=scratch, encoding='utf-8') as env_file:
        for name, value in settings.items():
            env_file.write(f'{name}={value}\n')
        env_file.flush()
        container = docker(
            'run', '--detach', '--pull', 'never', '--network', network,
            '--publish', f'127.0.0.1::{port}', '--env-file', env_file.name, service['Image'],
        )
    try:
        address = docker('port', container, f'{port}/tcp')
        if not re.fullmatch(r'127\.0\.0\.1:\d+', address):
            raise RuntimeError('Restored service must bind to loopback')
        endpoint = 'http://' + address
        for _ in range(60):
            try:
                call(endpoint, '', health_path, raw_response=True)
            except (URLError, ConnectionError, AuthRequestError) as error:
                if isinstance(error, AuthRequestError) and error.status != 503:
                    raise
                if docker('inspect', '--format', '{{.State.Running}}', container) != 'true':
                    raise RuntimeError('The restored service exited during startup') from None
                time.sleep(0.5)
            else:
                yield endpoint
                return
        raise RuntimeError('The restored local service did not become healthy')
    finally:
        subprocess.run(['docker', 'rm', '--force', container], check=True,
                       stdout=subprocess.DEVNULL)

def main():
    if os.environ.get('GITHUB_ACTIONS') != 'true':
        raise RuntimeError('Restored login requires the disposable GitHub Actions fixture')
    scratch = Path(os.environ['RUNNER_TEMP']).resolve()
    fixture = Path(os.environ['FLOTARYX_DISPOSABLE_AUDIT_UI_FIXTURE']).resolve()
    if not fixture.is_relative_to(scratch):
        raise RuntimeError('Expected synthetic credentials in the runner temporary directory')
    data = json.loads(fixture.read_text(encoding='utf-8'))

    source_auth, source_db, source_rest = json.loads(
        docker('inspect', SOURCE_AUTH, SOURCE_DB, SOURCE_REST),
    )
    if not re.fullmatch(r'(?:public\.ecr\.aws/)?supabase/(?:gotrue|auth):v2\.[\d.]+',
                        source_auth['Config']['Image']):
        raise RuntimeError('Unexpected local Auth image')
    if not re.fullmatch(r'(?:public\.ecr\.aws/)?supabase/postgrest:v[\d.]+',
                        source_rest['Config']['Image']):
        raise RuntimeError('Unexpected local PostgREST image')
    auth_nets = source_auth['NetworkSettings']['Networks']
    db_nets = source_db['NetworkSettings']['Networks']
    rest_nets = source_rest['NetworkSettings']['Networks']
    [network] = auth_nets.keys() & db_nets.keys() & rest_nets.keys()
    db_endpoint = db_nets[network]
    local_hosts = {SOURCE_DB, db_endpoint['IPAddress'], *(db_endpoint.get('Aliases') or [])}
    config = dict(item.split('=', 1) for item in source_auth['Config']['Env'])
    auth_uri = restored_database_uri(
        config.get('GOTRUE_DB_DATABASE_URL') or config.get('DATABASE_URL', ''), local_hosts,
    )
    rest_config = dict(item.split('=', 1) for item in source_rest['Config']['Env'])
    rest_uri = restored_database_uri(rest_config['PGRST_DB_URI'], local_hosts)
    jwt_secret = secrets.token_urlsafe(48)

    settings = {
        name: value for name, value in config.items()
        if name.startswith(('GOTRUE_DB_', 'GOTRUE_SECURITY_DB_'))
    }
    settings.update({
        'API_EXTERNAL_URL': 'http://127.0.0.1:9999',
        'GOTRUE_API_HOST': '0.0.0.0',
        'GOTRUE_API_PORT': '9999',
        'GOTRUE_DB_DRIVER': 'postgres',
        'GOTRUE_DB_DATABASE_URL': auth_uri,
        'GOTRUE_SITE_URL': 'http://127.0.0.1:9999',
        'GOTRUE_EXTERNAL_EMAIL_ENABLED': 'true',
        'GOTRUE_DISABLE_SIGNUP': 'true',
        'GOTRUE_JWT_SECRET': jwt_secret,
        'GOTRUE_JWT_AUD': 'authenticated',
        'GOTRUE_JWT_DEFAULT_GROUP_NAME': 'authenticated',
        'GOTRUE_MFA_TOTP_VERIFY_ENABLED': 'true',
    })
    with running_service(source_auth, settings, network, 9999, '/health', scratch) as api:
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
        rest_settings = {
            'PGRST_DB_URI': rest_uri,
            'PGRST_DB_SCHEMAS': 'public',
            'PGRST_DB_ANON_ROLE': 'anon',
            'PGRST_DB_CONFIG': 'false',
            'PGRST_JWT_SECRET': jwt_secret,
            'PGRST_SERVER_HOST': '0.0.0.0',
            'PGRST_SERVER_PORT': '3000',
        }
        with running_service(source_rest, rest_settings, network, 3000, '/', scratch) as rest_api:
            audit_path = '/rpc/list_fleet_audit'
            audit_params = {'p_company_id': str(UUID(data['company_id']))}
            assert call(rest_api, '', audit_path, audit_params, password) == []
            rows = call(rest_api, '', audit_path, audit_params, verified)
            matches = [row for row in rows if row['id'] == data['event_id']]
            assert len(matches) == 1
            event = matches[0]
            assert event['source'] == 'issue' and event['subject_id'] == data['issue_id']
            assert event['event_type'] == 'issue_status' and event['current_value'] == 'closed'
            print('PASS: restored PostgREST serves the original audit event after MFA and denies AAL1.')


if __name__ == '__main__':
    main()
