#!/usr/bin/env python3
"""Read public signer fingerprints after apksigner has verified the APK."""
import re
import sys
from pathlib import Path


def extract(text):
    # Build Tools 37 uses 'V2 Signer:' or SDK ranges instead of '#1'.
    fingerprints = {
        match.lower()
        for match in re.findall(
            r"^(?:Signer (?:#\d+|\(minSdkVersion=[^\r\n]+\))|V2 Signer:) certificate SHA-256 digest: ([0-9a-fA-F]{64})\s*$",
            text,
            re.MULTILINE,
        )
    }
    if len(fingerprints) != 1:
        raise ValueError("Expected one unique APK signing certificate across all SDK ranges.")
    return fingerprints.pop()


if __name__ == "__main__":
    try:
        print(extract(Path(sys.argv[1]).read_text()))
    except (ValueError, OSError, IndexError) as error:
        print(f"::error::{error}", file=sys.stderr)
        sys.exit(1)
