#!/usr/bin/env python3
"""Print what the dashboard needs to talk to this node: certificate path, fingerprint and control token.

    sudo pkghive identity            # human readable
    sudo pkghive identity --token    # just the token
"""

import argparse
import os

import pkghive_control
import pkghive_tls


def main():
    ap = argparse.ArgumentParser(description="pkghive identity")
    ap.add_argument("--token", action="store_true", help="print only the control token")
    ap.add_argument("--fingerprint", action="store_true", help="print only the certificate fingerprint")
    args = ap.parse_args()
    token = pkghive_control.load_token()
    cert = os.path.join(pkghive_tls.state_dir(), "tls", "cert.pem")
    try:
        fp = pkghive_tls.fingerprint_pem(cert)
    except OSError:
        fp = ""
    if args.token:
        print(token)
    elif args.fingerprint:
        print(fp)
    else:
        print(f"certificate : {cert if fp else '(none yet: start the node once)'}")
        print(f"fingerprint : sha256:{fp}")
        print(f"token       : {token}")
        print("Give the dashboard the certificate file (PKGHIVE_CORE_CERT) and the token (PKGHIVE_CORE_TOKEN_FILE).")


if __name__ == "__main__":
    main()
