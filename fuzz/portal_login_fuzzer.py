# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Fuzzes the untrusted-network parsers in packages/portal-login/plasma-fusion-portal-login
# (docs/parts/portal-login.md, docs/parts/ci.md "Fuzzing"). An input is four sections separated by
# NUL bytes: a raw candidate URL (also fed to meta-refresh and relative join parsing), an HTML/JS
# body, a CAPPORT JSON response body, and a gzip payload. Checked: no unhandled exception; any URL
# accepted by validate_url strictly uses http:// or https://, fits within 2048 UTF-8 bytes, has no
# control/whitespace/forbidden characters or credentials, and never admits loopback, unspecified,
# multicast, numeric/hex IP shorthand, or disallowed probe hosts; bounded gzip decompression never
# exceeds MAX_BODY_BYTES; CAPPORT responses return only well-formed online or strict HTTPS results.
#   python3 fuzz/portal_login_fuzzer.py [libFuzzer options] [corpus directory...]
import http.client
import ipaddress
import sys
import unicodedata
from urllib.parse import urlsplit

import atheris

import load_tool

TOOL = "packages/portal-login/plasma-fusion-portal-login"
tool = load_tool.load(TOOL, "plasma_fusion_portal_login")
DEFAULT_BASE = "http://networkcheck.kde.org/check"
FORBIDDEN_CHARS = frozenset('<>"\\`')


def check(ok, what):
    if not ok:
        raise AssertionError(what)


def check_accepted_url(url, *, require_https=False):
    """Assert security invariants on every URL accepted by validate_url (allow_loopback=False)."""
    check(isinstance(url, str) and bool(url), f"accepted non-string or empty URL: {url!r}")
    encoded = url.encode("utf-8")
    check(len(encoded) <= tool.MAX_URL_LENGTH, f"URL exceeds {tool.MAX_URL_LENGTH} UTF-8 bytes: {len(encoded)}")
    lower = url.lower()
    if require_https:
        check(lower.startswith("https://"), f"HTTPS-only URL lacks https:// prefix: {url!r}")
    else:
        check(lower.startswith(("http://", "https://")), f"URL lacks http(s):// prefix: {url!r}")
    for ch in url:
        code = ord(ch)
        check(code > 0x20 and code != 0x7F and not (0x80 <= code <= 0x9F), f"control/space char {ch!r} in {url!r}")
        check(ch not in FORBIDDEN_CHARS, f"forbidden char {ch!r} in {url!r}")
        if code >= 0x80:
            check(unicodedata.category(ch) not in ("Cc", "Cf", "Zl", "Zp"), f"invisible/separator {ch!r} in {url!r}")
    parsed = urlsplit(url)
    expected_schemes = ("https",) if require_https else ("http", "https")
    check(parsed.scheme in expected_schemes, f"unexpected scheme {parsed.scheme!r} in {url!r}")
    check(parsed.username is None and parsed.password is None and "@" not in parsed.netloc,
          f"credentials admitted in URL: {url!r}")
    if parsed.port is not None:
        check(1 <= parsed.port <= 65535, f"out-of-range port {parsed.port!r} in {url!r}")
    host = parsed.hostname
    check(isinstance(host, str) and bool(host) and host.isascii() and len(host) <= 253,
          f"invalid host {host!r} in {url!r}")
    try:
        addr = ipaddress.ip_address(host)
    except ValueError:
        clean = host[:-1] if host.endswith(".") else host
        lower_host = clean.lower()
        check(lower_host != "localhost" and not lower_host.endswith(".localhost"),
              f"localhost bypassed validate_url: {url!r}")
        last = lower_host.split(".")[-1]
        is_hex = last.startswith("0x") and len(last) > 2 and all(c in "0123456789abcdef" for c in last[2:])
        check(not last.isdigit() and not is_hex, f"numeric/hex IP shorthand bypassed validate_url: {url!r}")
    else:
        targets = [addr]
        if isinstance(addr, ipaddress.IPv6Address) and addr.ipv4_mapped is not None:
            targets.append(addr.ipv4_mapped)
        for item in targets:
            check(not item.is_loopback, f"loopback IP bypassed validate_url: {url!r}")
            check(not item.is_unspecified, f"unspecified IP bypassed validate_url: {url!r}")
            check(not item.is_multicast, f"multicast IP bypassed validate_url: {url!r}")
    if parsed.scheme == "http":
        check(not tool.is_hsts_probe_host(host), f"HSTS probe host over HTTP admitted: {url!r}")
    else:
        check(not tool.is_known_probe_host(host), f"known probe host over HTTPS admitted: {url!r}")


def check_candidate(candidate):
    accepted = tool.validate_url(candidate)
    if accepted is not None:
        check(accepted == candidate, f"validate_url mutated input {candidate!r} -> {accepted!r}")
        check_accepted_url(accepted, require_https=False)
    accepted_https = tool.validate_url(candidate, require_https=True)
    if accepted_https is not None:
        check(accepted_https == candidate, f"validate_url(https) mutated input {candidate!r} -> {accepted_https!r}")
        check_accepted_url(accepted_https, require_https=True)
        check(accepted == accepted_https, f"HTTPS-valid URL rejected by default validate_url: {candidate!r}")


def check_capport_result(result):
    if result is None:
        return
    check(isinstance(result, dict), f"CAPPORT result is not dict: {result!r}")
    check(result.get("source") == "capport", f"unexpected CAPPORT source: {result!r}")
    status = result.get("status")
    if status == "online":
        check(set(result.keys()) == {"status", "source"}, f"extra keys in online CAPPORT result: {result!r}")
    elif status == "open":
        check(set(result.keys()) == {"status", "url", "source"}, f"unexpected keys in open CAPPORT result: {result!r}")
        check_accepted_url(result["url"], require_https=True)
    else:
        raise AssertionError(f"unexpected CAPPORT status: {result!r}")


def TestOneInput(data):
    parts = (data.split(b"\0", 3) + [b""] * 4)[:4]

    # 1. URL validation, meta-refresh attribute parsing and relative candidate joining.
    url_text = parts[0][: tool.MAX_URL_LENGTH + 64].decode("utf-8", "replace")
    check_candidate(url_text)
    meta_raw = tool._extract_meta_refresh_url(url_text)
    if meta_raw is not None:
        check(isinstance(meta_raw, str) and bool(meta_raw), f"empty meta refresh url: {meta_raw!r}")
        joined_meta = tool._join_candidate(DEFAULT_BASE, meta_raw)
        if joined_meta is not None:
            check_candidate(joined_meta)
    joined = tool._join_candidate(DEFAULT_BASE, url_text)
    if joined is not None:
        check_candidate(joined)

    # 2. HTML redirect extraction (<base href>, <meta refresh>, <script>) and direct JS tokenizer.
    html_bytes = parts[1][: tool.MAX_BODY_BYTES]
    html_text = html_bytes.decode("utf-8", "replace")
    base_url = url_text if tool.validate_url(url_text) is not None else DEFAULT_BASE
    extracted = tool.extract_html_redirects(html_text, base_url)
    check(isinstance(extracted, list), f"extract_html_redirects returned {type(extracted).__name__}")
    check(len(extracted) == len(set(extracted)), f"duplicate extracted redirects: {extracted!r}")
    for candidate in extracted:
        check(isinstance(candidate, str) and bool(candidate), f"invalid extracted candidate: {candidate!r}")
        check_candidate(candidate)

    tokens = tool._tokenize_js(html_text)
    for tok in tokens:
        check(isinstance(tok, tuple) and len(tok) == 3 and isinstance(tok[2], bool), f"malformed JS token: {tok!r}")
    for js_url in tool._extract_js_redirects(html_text):
        check(isinstance(js_url, str), f"non-string JS redirect: {js_url!r}")
        joined_js = tool._join_candidate(base_url, js_url)
        if joined_js is not None:
            check_candidate(joined_js)

    check(isinstance(tool._is_html_response({"content-type": ""}, html_text), bool), "_is_html_response not bool")
    check(isinstance(tool.is_online_response(200, {}, html_bytes), bool), "is_online_response not bool")

    # 3. RFC 8908 CAPPORT JSON validation.
    capport_bytes = parts[2][: tool.MAX_BODY_BYTES + 16]
    check_capport_result(tool.parse_capport_response(capport_bytes))

    # 4. Bounded gzip decompression (both complete and cap-truncated modes).
    gzip_bytes = parts[3][: tool.MAX_BODY_BYTES]
    for truncated in (False, True):
        try:
            decoded = tool.decode_gzip_bounded(gzip_bytes, truncated_by_cap=truncated)
        except http.client.HTTPException:
            continue
        check(isinstance(decoded, bytes), f"decode_gzip_bounded returned {type(decoded).__name__}")
        check(len(decoded) <= tool.MAX_BODY_BYTES,
              f"decode_gzip_bounded exceeded cap: {len(decoded)} > {tool.MAX_BODY_BYTES}")
        if decoded:
            check_capport_result(tool.parse_capport_response(decoded))
            for candidate in tool.extract_html_redirects(decoded.decode("utf-8", "replace"), DEFAULT_BASE):
                check_candidate(candidate)


if __name__ == "__main__":
    atheris.Setup(sys.argv, TestOneInput)
    atheris.Fuzz()
