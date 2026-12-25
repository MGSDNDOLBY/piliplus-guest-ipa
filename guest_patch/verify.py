#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""检查本地游客模式补丁是否已完整应用。用法: python verify.py <源码根目录>"""
import sys
from pathlib import Path

CHECKS = [
    ("lib/guest/guest_store.dart", "class GuestStore"),
    ("lib/guest/guest_api.dart", "class GuestInterceptor extends Interceptor"),
    ("lib/guest/guest_api.dart", "static void patchNav(Response response)"),
    ("lib/guest/guest_mode.dart", "abstract final class GuestMode"),
    ("lib/main.dart", "GuestMode.install();"),
    ("lib/http/init.dart", "dio.interceptors.add(GuestInterceptor());"),
    ("lib/utils/accounts.dart", "GuestAccount.instance"),
    ("lib/utils/accounts/account.dart", "final class GuestAccount extends Account"),
]


def main() -> int:
    root = Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
    ok = True
    for rel, needle in CHECKS:
        p = root / rel
        found = p.exists() and needle in p.read_text(encoding="utf-8")
        print(("  OK   " if found else "  MISS ") + rel)
        ok = ok and found
    print("\n补丁完整" if ok else "\n补丁不完整")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
