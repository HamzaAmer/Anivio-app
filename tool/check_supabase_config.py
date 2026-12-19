#!/usr/bin/env python3
"""Validate the client configuration without logging keys or response bodies."""
import base64
import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request


def validate(url, key):
    parsed = urllib.parse.urlsplit(url)
    if (
        parsed.scheme != "https"
        or not re.fullmatch(r"[a-z0-9]{20}\.supabase\.co", parsed.netloc)
        or parsed.path not in ("", "/")
        or parsed.query
        or parsed.fragment
    ):
        raise ValueError("SUPABASE_URL must be the hosted project's HTTPS URL.")
    if not key or key != key.strip() or "\n" in key or "\r" in key:
        raise ValueError("SUPABASE_ANON_KEY is missing or contains whitespace.")
    if key.startswith("sb_publishable_"):
        return url.rstrip("/")
    try:
        parts = key.split(".")
        if len(parts) != 3:
            raise ValueError()
        claims = json.loads(base64.urlsafe_b64decode(parts[1] + "=" * (-len(parts[1]) % 4)))
        if claims.get("role") != "anon" or claims.get("ref") != parsed.hostname.split(".")[0]:
            raise ValueError()
    except (ValueError, TypeError, AttributeError, UnicodeError):
        raise ValueError("Use the matching project's public anon/publishable key; privileged keys are forbidden.") from None
    # Claim inspection is only a configuration check. Supabase validates the key.
    return url.rstrip("/")


def main():
    try:
        url = validate(os.environ.get("SUPABASE_URL", ""), os.environ.get("SUPABASE_ANON_KEY", ""))
        request = urllib.request.Request(
            url + "/auth/v1/settings",
            headers={"apikey": os.environ["SUPABASE_ANON_KEY"], "Accept": "application/json"},
        )
        # Refuse redirects so the public key is sent only to the configured host.
        class NoRedirect(urllib.request.HTTPRedirectHandler):
            def redirect_request(self, req, fp, code, msg, headers, newurl):
                return None

        with urllib.request.build_opener(NoRedirect()).open(request, timeout=30) as response:
            settings = json.loads(response.read(65537))
        providers = settings.get("external", {})
        if providers.get("email") is not True or providers.get("google") is not True:
            raise ValueError("Supabase must have both email and Google authentication enabled.")
        if settings.get("disable_signup") is not False:
            raise ValueError("Supabase signup availability was not confirmed.")
    except urllib.error.HTTPError as error:
        print(f"::error::Supabase configuration request failed (HTTP {error.code}); response omitted.")
        return 1
    except (ValueError, OSError, urllib.error.URLError):
        print("::error::Supabase configuration is invalid, unreachable, or email/Google signup is unavailable; key omitted.")
        return 1
    print("PASS: Supabase accepted the public client key; email and Google providers are enabled; signup is allowed.")
    print("OAuth redirect allowlists, delivery of confirmation email, and device login still need acceptance testing.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
