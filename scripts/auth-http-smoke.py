#!/usr/bin/env python3
"""Local integrated HTTP smoke, no secret/response logging, no fixture deletion."""
import http.cookiejar
import json
import secrets
import sys
import urllib.error
import urllib.request

BASE = "http://127.0.0.1:8081"
REFRESH = "FOODORDER_REFRESH_INTEGRATED"
CSRF = "FOODORDER_CSRF_INTEGRATED"
checks = 0


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def check(label, condition):
    global checks
    if not condition:
        raise RuntimeError(label)
    checks += 1
    print(f"PASS {label}", flush=True)


class Client:
    def __init__(self):
        self.jar = http.cookiejar.CookieJar()
        self.opener = urllib.request.build_opener(
            urllib.request.ProxyHandler({}), NoRedirect(), urllib.request.HTTPCookieProcessor(self.jar)
        )
        self.csrf = None

    def request(self, label, method, path, status, *, body=None, token=None,
                auth_post=False, origin=None, cookie_override=None, reason=None, skip_csrf=False):
        headers = {"Accept": "application/json"}
        if body is not None:
            headers["Content-Type"] = "application/json"
        if token is not None:
            headers["Authorization"] = "Bearer " + token
        if auth_post:
            headers["Origin"] = origin or BASE
            if not skip_csrf and self.csrf is not None:
                headers["X-CSRF-Token"] = self.csrf
        if cookie_override is not None:
            # Explicit replay of only the old refresh value; retain the CSRF cookie.
            headers["Cookie"] = f"{REFRESH}={cookie_override}; {CSRF}={self.cookie(CSRF)}"
        req = urllib.request.Request(BASE + path, data=None if body is None else json.dumps(body).encode(),
                                     headers=headers, method=method)
        try:
            response = self.opener.open(req, timeout=15)
        except urllib.error.HTTPError as error:
            response = error
        with response:
            actual, response_headers, raw = response.code, response.headers, response.read()
        check(f"{label}: HTTP {status} (actual {actual})", actual == status)
        if raw and "application/json" in response_headers.get("Content-Type", ""):
            data = json.loads(raw)
        else:
            data = {}
        if reason is not None:
            check(f"{label}: reason", data.get("error", {}).get("reason") == reason)
        return data, response_headers, raw

    def cookie(self, name):
        items = [c for c in self.jar if c.name == name]
        if len(items) != 1:
            raise RuntimeError("Expected exactly one local cookie")
        return items[0].value

    def bootstrap(self):
        data, headers, _ = self.request("A01 CSRF", "GET", "/api/auth/csrf", 200)
        self.csrf = data["data"]["csrfToken"]
        check("A01 CSRF cookie/response", bool(self.csrf) and bool(self.cookie(CSRF))
              and "no-store" in headers.get("Cache-Control", ""))

    def login(self, credentials):
        self.bootstrap()
        data, headers, _ = self.request("A03 login", "POST", "/api/auth/login", 200,
                                        body=credentials, auth_post=True)
        self.csrf = None
        grant = data["data"]
        check("A03 access expiry and no raw refresh in JSON",
              grant.get("accessTokenExpiresInSeconds") == 900
              and bool(grant.get("accessToken")) and "refreshToken" not in grant)
        assert_refresh_cookie(headers)
        return grant["accessToken"]


def assert_refresh_cookie(headers, expired=False):
    matches = [v for v in headers.get_all("Set-Cookie", []) if v.startswith(REFRESH + "=")]
    check("Refresh cookie sent once", len(matches) == 1)
    attrs = matches[0].split(";")[1:]
    flags = {v.strip().lower() for v in attrs}
    check("Refresh cookie HttpOnly/Strict/auth path/host-only",
          {"httponly", "samesite=strict", "path=/api/auth"} <= flags
          and "secure" not in flags and not any(v.startswith("domain=") for v in flags))
    age = next((int(v.split("=", 1)[1]) for v in flags if v.startswith("max-age=")), -1)
    check("Refresh cookie lifetime", age == 0 if expired else 0 < age <= 604800)


def main():
    a, b = Client(), Client()
    email = f"auth-smoke-{secrets.token_hex(8)}@example.invalid"
    credentials = {"email": email, "password": secrets.token_urlsafe(24)}
    signup = dict(credentials, nickname="통합테스트")
    a.request("Web root", "GET", "/", 200)
    a.request("SPA direct route", "GET", "/orders", 200)
    a.request("Actuator external block", "GET", "/actuator/health", 404)
    a.request("Unimplemented order endpoint", "GET", "/api/orders", 403)
    a.bootstrap()
    a.request("A02 missing CSRF", "POST", "/api/auth/signup", 403, body=signup,
              auth_post=True, skip_csrf=True, reason="CSRF_INVALID")
    a.request("A02 wrong Origin", "POST", "/api/auth/signup", 403, body=signup,
              auth_post=True, origin="http://127.0.0.1:5173", reason="CSRF_INVALID")
    data, _, _ = a.request("A02 signup", "POST", "/api/auth/signup", 201, body=signup, auth_post=True)
    user_id = data["data"]["id"]
    check("A02 CUSTOMER and string ID", isinstance(user_id, str) and data["data"]["role"] == "CUSTOMER")
    a.request("A02 duplicate", "POST", "/api/auth/signup", 409, body=signup, auth_post=True, reason="EMAIL_DUPLICATE")
    a.request("A03 wrong password", "POST", "/api/auth/login", 401,
              body=dict(credentials, password="fixture-incorrect"), auth_post=True, reason="LOGIN_FAILED")
    token1 = a.login(credentials)
    token_other = b.login(credentials)
    a.bootstrap()
    b.bootstrap()
    a.request("A06 cookie only", "GET", "/api/users/me", 401)
    me, _, _ = a.request("A06 identity", "GET", "/api/users/me", 200, token=token1)
    check("A06 self/no password hash", me["data"]["id"] == user_id and "passwordHash" not in me["data"])
    a.request("A07 injected role", "PATCH", "/api/users/me", 400,
              body={"nickname": "권한조작", "role": "ADMIN"}, token=token1, reason="INVALID_FIELD")
    data, _, _ = a.request("A07 nickname", "PATCH", "/api/users/me", 200,
                           body={"nickname": "통합검증완료"}, token=token1)
    check("A07 correct user", data["data"]["id"] == user_id and data["data"]["nickname"] == "통합검증완료")
    old_refresh = a.cookie(REFRESH)
    data, headers, _ = a.request("A04 rotate", "POST", "/api/auth/refresh", 200, auth_post=True)
    token2 = data["data"]["accessToken"]
    assert_refresh_cookie(headers)
    check("A04 new token values", token2 != token1 and a.cookie(REFRESH) != old_refresh)
    a.request("A04 replay", "POST", "/api/auth/refresh", 401, auth_post=True,
              cookie_override=old_refresh, reason="SESSION_REVOKED")
    a.request("A06 revoked old Access", "GET", "/api/users/me", 401, token=token1, reason="SESSION_REVOKED")
    a.request("A06 revoked new Access", "GET", "/api/users/me", 401, token=token2, reason="SESSION_REVOKED")
    b.request("A06 other login unaffected", "GET", "/api/users/me", 200, token=token_other)
    _, headers, raw = b.request("A05 logout", "POST", "/api/auth/logout", 204, auth_post=True)
    check("A05 empty response", raw == b"")
    assert_refresh_cookie(headers, expired=True)
    b.request("A06 after logout", "GET", "/api/users/me", 401, token=token_other, reason="SESSION_REVOKED")
    b.bootstrap()
    b.request("A04 after logout", "POST", "/api/auth/refresh", 401, auth_post=True, reason="TOKEN_INVALID")
    print(f"AUTH HTTP SMOKE PASS: {checks} checks (A01-A07, real integrated HTTP).")


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        # Do not print traceback, raw HTTP payloads, credentials, or token values.
        if isinstance(error, RuntimeError) and not isinstance(error, urllib.error.URLError):
            print("AUTH HTTP SMOKE FAILED:", str(error), file=sys.stderr)
        else:
            print("AUTH HTTP SMOKE FAILED:", type(error).__name__, file=sys.stderr)
        sys.exit(1)
