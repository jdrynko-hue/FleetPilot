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


class AuthRequestError(RuntimeError):
    def __init__(self, path, status, detail):
        super().__init__(f'{path} returned HTTP {status}{detail}')
        self.status = status


def call(api, key, path, payload=None, token=None, method=None, *,
         return_rows=False, content_type='application/json', raw_response=False):
    headers = {'apikey': key, 'Content-Type': content_type}
    if return_rows:
        headers['Prefer'] = 'return=representation'
    if token:
        headers['Authorization'] = 'Bearer ' + token
    data = payload
    if payload is not None and content_type == 'application/json':
        data = json.dumps(payload).encode()
    request = Request(api + path, headers=headers, method=method, data=data)
    try:
        with urlopen(request, timeout=15) as response:
            if raw_response:
                return response.read()
            return None if response.status == 204 else json.load(response)
    except HTTPError as error:
        try:
            body = json.load(error)
            error_code = body.get('error_code') or body.get('code')
        except (AttributeError, ValueError):
            error_code = None
        detail = f' ({error_code})' if isinstance(error_code, str) and re.fullmatch(
            r'[a-z_]{1,64}', error_code
        ) else ''
        raise AuthRequestError(path, error.code, detail) from None


def verify_fleet_document_access(api, key, company, vehicle, restored, first_factor, outsider):
    object_name = f'{company}/{str(UUID(vehicle))}/1764714000000000.pdf'
    document = 'fleetpilot-documents/' + object_name
    bucket_path = '/storage/v1/object/'
    upload = bucket_path + document
    download = bucket_path + 'authenticated/' + document
    sign = bucket_path + 'sign/' + document
    pdf = b'%PDF-1.4\n%%EOF\n'

    def expect_denied(operation, account, path, **options):
        try:
            call(api, key, path, **options)
        except AuthRequestError as error:
            # Storage API versions can wrap permission errors as 400 or hide
            # private objects with 404. The identical owner request must pass.
            if error.status not in {400, 401, 403, 404}:
                raise
        else:
            raise AssertionError(f'{account} unexpectedly performed {operation}')

    for account, token in (('password-only owner', first_factor), ('outside account', outsider)):
        expect_denied('document upload', account, upload, payload=pdf, token=token,
                      content_type='application/pdf')

    call(api, key, upload, payload=pdf, token=restored, content_type='application/pdf')
    assert call(api, key, download, token=restored, raw_response=True) == pdf
    assert call(api, key, sign, {'expiresIn': 120}, restored)['signedURL']

    for account, token in (('password-only owner', first_factor), ('outside account', outsider)):
        expect_denied('document download', account, download, token=token, raw_response=True)
        expect_denied('signed URL creation', account, sign, payload={'expiresIn': 120}, token=token)

    print('PASS: Fleet Storage upload, exact download and signed URL allowed for AAL2 owner; AAL1 owner and AAL2 outsider denied.')

def verify_fleet_garage_access(request, company, shop, issue, owner, password_only, outsider, workshop):
    rpc = '/rest/v1/rpc/'
    connection = {'p_company': company, 'p_shop': shop}
    work_request = {**connection, 'p_issue': issue}

    def expect_forbidden(name, params, token):
        try:
            request(rpc + name, params, token)
        except AuthRequestError as error:
            if error.status != 403:
                raise
        else:
            raise AssertionError(f'{name} unexpectedly allowed for a restricted account')

    for token in (password_only, outsider, workshop):
        expect_forbidden('garage_fleet_request_connection', connection, token)
    connection_id = str(UUID(request(rpc + 'garage_fleet_request_connection', connection, owner)))
    assert request(rpc + 'garage_fleet_accept_connection', connection, workshop) == connection_id

    for token in (password_only, outsider, workshop):
        expect_forbidden('garage_fleet_send_request', work_request, token)
    request_id = str(UUID(request(rpc + 'garage_fleet_send_request', work_request, owner)))

    list_requests = rpc + 'garage_fleet_requests_for_me'
    for token in (owner, workshop):
        rows = request(list_requests, {}, token)
        assert len(rows) == 1 and rows[0]['request_id'] == request_id
        assert rows[0]['company_id'] == company and rows[0]['workspace_id'] == shop
    for token in (password_only, outsider):
        assert request(list_requests, {}, token) == []
        expect_forbidden('garage_fleet_snapshot', {'p_request': request_id}, token)

    print('PASS: Fleet–Garage connection, issue sharing and request visibility respect owner MFA and membership.')

def verify_audit_role_matrix(api, key, signup, owner):
    def rpc(name, params, token=owner):
        return call(api, key, '/rest/v1/rpc/' + name, params, token)

    def create_audited_fleet(label):
        company = str(UUID(rpc('create_company_for_current_user', {
            '_name': f'Disposable audit roles {label}', '_country': 'GB', '_currency': 'GBP',
        })))
        vehicle = call(api, key, '/rest/v1/vehicles', {
            'company_id': company,
            'registration': f'QA-AUDIT-ROLE-{label}',
        }, owner, return_rows=True)[0]
        issue = call(api, key, '/rest/v1/issues', {
            'company_id': company,
            'vehicle_id': vehicle['id'],
            'title': f'Disposable audit role event {label}',
        }, owner, return_rows=True)[0]
        issue_id = str(UUID(issue['id']))
        call(api, key, '/rest/v1/issues?id=eq.' + issue_id, {
            'status': 'closed',
        }, owner, method='PATCH')
        return company, issue_id

    def audit(company, token=owner):
        return rpc('list_fleet_audit', {'p_company_id': company}, token)

    fleet_a, issue_a = create_audited_fleet('A')
    fleet_b, issue_b = create_audited_fleet('B')
    assert any(event['source'] == 'issue' and event['subject_id'] == issue_b
               for event in audit(fleet_b))

    actors = {}
    for role in ('admin', 'manager', 'viewer', 'driver'):
        actor = signup('audit-' + role)
        code = rpc('create_company_invite', {
            '_company_id': fleet_a,
            '_email': actor['user']['email'],
            '_role': 'viewer' if role == 'manager' else role,
        })
        assert rpc('accept_company_invite', {'_invite_code': code}, actor['access_token']) == fleet_a
        actors[role] = actor

    manager = actors['manager']
    manager_id = str(UUID(manager['user']['id']))
    assert audit(fleet_a, manager['access_token']) == []
    rpc('update_company_member_role', {
        '_company_id': fleet_a, '_user_id': manager_id, '_role': 'manager',
    })

    admin_events = audit(fleet_a, actors['admin']['access_token'])
    assert {event['source'] for event in admin_events} == {'access', 'issue', 'role'}
    assert any(event['source'] == 'role' and event['subject_id'] == manager_id
               and event['previous_value'] == 'viewer' and event['current_value'] == 'manager'
               for event in admin_events)
    manager_events = audit(fleet_a, manager['access_token'])
    assert [(event['source'], event['subject_id']) for event in manager_events] == [('issue', issue_a)]
    for role in ('viewer', 'driver'):
        assert audit(fleet_a, actors[role]['access_token']) == []
    for role, actor in actors.items():
        assert audit(fleet_b, actor['access_token']) == [], f'{role} read another Fleet audit'

    rpc('update_company_member_role', {
        '_company_id': fleet_a, '_user_id': manager_id, '_role': 'viewer',
    })
    assert audit(fleet_a, manager['access_token']) == []
    print('PASS: real Auth audit role matrix, other-Fleet denial and manager downgrade on the same session.')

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
    service_key = os.environ['FLOTARYX_DISPOSABLE_SERVICE_ROLE']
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
        return verified

    primary = enroll('Disposable primary authenticator', password_only)
    primary_session = verify(primary, password_only)['access_token']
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
    assert request(members_path, company_params, recovered['access_token']) == members
    print('PASS: real Supabase Auth TOTP enrollment, password-only denial and Fleet recovery with the backup factor.')

    # The support decision is outside Auth. CI simulates only the technical
    # execution of an already-authorized reset on this disposable account.
    user_id = str(UUID(signed_up['user']['id']))
    for lost_factor in (primary, backup):
        factor_id = str(UUID(lost_factor['id']))
        call(api, service_key, f'/auth/v1/admin/users/{user_id}/factors/{factor_id}',
             token=service_key, method='DELETE')

    refresh_path = '/auth/v1/token?grant_type=refresh_token'
    try:
        refreshed = request(refresh_path, {'refresh_token': recovered['refresh_token']})
    except AuthRequestError as error:
        if error.status not in {400, 401, 403}:
            raise
        print('PASS: pre-reset session could not be refreshed.')
    else:
        assert request(members_path, company_params, refreshed['access_token']) == []
        print('PASS: refreshed pre-reset session had no privileged Fleet access.')

    restarted = request('/auth/v1/token?grant_type=password', credentials)['access_token']
    user = request('/auth/v1/user', token=restarted)
    assert not any(factor['status'] == 'verified' for factor in user.get('factors', []))
    assert request(members_path, company_params, restarted) == []
    replacement = enroll('Disposable replacement authenticator', restarted)
    restored = verify(replacement, restarted)['access_token']
    assert request(members_path, company_params, restored) == members
    print('PASS: operator reset of both lost factors and Fleet access only after new MFA.')

    vehicle = call(api, key, '/rest/v1/vehicles', {
        'company_id': company,
        'registration': 'QA-MFA-AUDIT',
    }, restored, return_rows=True)[0]
    issue = call(api, key, '/rest/v1/issues', {
        'company_id': company,
        'vehicle_id': vehicle['id'],
        'title': 'Disposable Fleet audit status change',
    }, restored, return_rows=True)[0]
    issue_id = str(UUID(issue['id']))
    call(api, key, '/rest/v1/issues?id=eq.' + issue_id, {
        'status': 'closed',
    }, restored, method='PATCH')

    audit_path = '/rest/v1/rpc/list_fleet_audit'
    audit_params = {'p_company_id': company}
    entries = request(audit_path, audit_params, restored)
    changes = [entry for entry in entries
               if entry['source'] == 'issue' and entry['subject_id'] == issue_id]
    assert len(changes) == 1
    change = changes[0]
    assert change['event_type'] == 'issue_status'
    assert change['previous_value'] == 'open' and change['current_value'] == 'closed'
    assert change['actor_id'] == user_id

    first_factor = request('/auth/v1/token?grant_type=password', credentials)['access_token']
    assert request(audit_path, audit_params, first_factor) == []
    def signup(label):
        return request('/auth/v1/signup', {
            'email': f'fleet-{label}-{uuid4().hex}@example.com',
            'password': 'Qa9!' + secrets.token_urlsafe(24),
        })

    outsider = signup('audit-outsider')['access_token']
    assert request(audit_path, audit_params, outsider) == []
    outsider_factor = enroll('Disposable outside authenticator', outsider)
    verified_outsider = verify(outsider_factor, outsider)['access_token']
    assert request(audit_path, audit_params, verified_outsider) == []
    print('PASS: real Fleet audit event via PostgREST, owner MFA and outsider isolation after MFA.')

    verify_fleet_document_access(api, key, company, vehicle['id'], restored, first_factor, verified_outsider)

    workshop = signup('workshop-owner')
    shop = call(api, key, '/rest/v1/garage_workspaces', {
        'owner_user_id': workshop['user']['id'],
        'name': 'Disposable MFA workshop',
        'country': 'GB',
        'currency': 'GBP',
    }, workshop['access_token'], return_rows=True)[0]
    open_issue = call(api, key, '/rest/v1/issues', {
        'company_id': company,
        'vehicle_id': vehicle['id'],
        'title': 'Disposable Fleet–Garage MFA access',
    }, restored, return_rows=True)[0]
    verify_fleet_garage_access(
        request, company, shop['id'], open_issue['id'],
        restored, first_factor, verified_outsider, workshop['access_token'],
    )

    verify_audit_role_matrix(api, key, signup, verified_outsider)


    fixture_path = os.environ.get('FLOTARYX_DISPOSABLE_AUDIT_UI_FIXTURE')
    if fixture_path:
        # Used only by the following UI step on the same disposable CI runner.
        with open(fixture_path, 'x', encoding='utf-8',
                  opener=lambda path, flags: os.open(path, flags, 0o600)) as fixture:
            json.dump({
                'email': credentials['email'],
                'password': credentials['password'],
                'totp': replacement['totp']['secret'],
                'earliest_code_time': int(time.time() // 30 + 1) * 30,
                'company_id': company,
                'event_id': str(UUID(change['id'])),
                'issue_id': issue_id,
            }, fixture)


if __name__ == '__main__':
    main()
