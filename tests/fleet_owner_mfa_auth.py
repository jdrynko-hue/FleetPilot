"""Exercise enrolment and the Fleet RLS boundary on disposable Supabase Auth."""
import base64
import hashlib
import hmac
import json
import os
import re
import secrets
import struct
import time
from urllib.error import HTTPError
from urllib.parse import urlsplit
from urllib.request import Request, urlopen
from uuid import UUID, uuid4


def call(api, key, path, payload=None, token=None):
    headers = {'apikey': key, 'Content-Type': 'application/json'}
    if token:
        headers['Authorization'] = 'Bearer ' + token
    request = Request(
        api + path, headers=headers,
        data=None if payload is None else json.dumps(payload).encode(),
    )
    try:
        with urlopen(request, timeout=15) as response:
            return json.load(response)
    except HTTPError as error:
        try:
            body = json.load(error)
            error_code = body.get('error_code') or body.get('code')
        except (AttributeError, ValueError):
            error_code = None
        detail = f' ({error_code})' if isinstance(error_code, str) and re.fullmatch(
            r'[a-z_]{1,64}', error_code
        ) else ''
        raise RuntimeError(f'{path} returned HTTP {error.code}{detail}') from None


def totp(secret):
    remaining = 30 - (time.time() % 30)
    if remaining < 4:
        time.sleep(remaining + 0.25)
    padded = secret.upper() + '=' * (-len(secret) % 8)
    key = base64.b32decode(padded)
    digest = hmac.new(key, struct.pack('>Q', int(time.time()) // 30), hashlib.sha1).digest()
    offset = digest[-1] & 15
    number = struct.unpack_from('>I', digest, offset)[0] & 0x7fffffff
    return f'{number % 1_000_000:06d}'


def main():
    api = os.environ['FLOTARYX_DISPOSABLE_API']
    key = os.environ['FLOTARYX_DISPOSABLE_ANON']
    url = urlsplit(api)
    if (url.scheme != 'http' or url.hostname not in {'127.0.0.1', 'localhost'}
            or url.username or url.password or url.path or url.query or url.fragment):
        raise ValueError('MFA test requires a disposable localhost Supabase endpoint')

    def request(path, payload=None, token=None):
        return call(api, key, path, payload, token)

    credentials = {
        'email': f'fleet-owner-mfa-{uuid4().hex}@example.com',
        'password': 'Qa9!' + secrets.token_urlsafe(24),
    }
    signed_up = request('/auth/v1/signup', credentials)
    password_only = signed_up['access_token']
    company = str(UUID(request('/rest/v1/rpc/create_company_for_current_user', {
        '_name': 'Disposable Fleet MFA', '_country': 'GB', '_currency': 'GBP',
    }, password_only)))
    members_path = '/rest/v1/rpc/list_company_members'
    company_params = {'_company_id': company}
    assert request(members_path, company_params, password_only) == []

    def enroll(name, token):
        return request('/auth/v1/factors', {
            'factor_type': 'totp', 'friendly_name': name,
        }, token)

    def verify(factor, token):
        factor_path = '/auth/v1/factors/' + str(UUID(factor['id']))
        challenge = request(factor_path + '/challenge', {}, token)
        verified = request(factor_path + '/verify', {
            'challenge_id': challenge['id'], 'code': totp(factor['totp']['secret']),
        }, token)
        return verified['access_token']

    primary = enroll('Disposable primary authenticator', password_only)
    primary_session = verify(primary, password_only)
    members = request(members_path, company_params, primary_session)
    assert len(members) == 1 and members[0]['role'] == 'owner'

    backup = enroll('Disposable backup authenticator', primary_session)
    verify(backup, primary_session)

    next_sign_in = request('/auth/v1/token?grant_type=password', credentials)
    new_session = next_sign_in['access_token']
    assert request(members_path, company_params, new_session) == []

    # The primary factor is intentionally never used in the recovering session.
    time.sleep(30 - (time.time() % 30) + 0.25)
    recovered = verify(backup, new_session)
    assert request(members_path, company_params, recovered) == members
    print('PASS: real Supabase Auth TOTP enrollment, password-only denial and Fleet recovery with the backup factor.')


if __name__ == '__main__':
    main()
