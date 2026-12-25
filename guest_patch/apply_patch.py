#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""把「本地游客模式」补丁应用到 PiliPlus 2.0.9.2 源码树。

用法:
    python apply_patch.py <源码根目录>

幂等：重复执行不会产生重复改动。
"""
import shutil
import sys
from pathlib import Path

PATCH_DIR = Path(__file__).resolve().parent
NEW_FILES = [
    "lib/guest/guest_store.dart",
    "lib/guest/guest_api.dart",
    "lib/guest/guest_mode.dart",
]

REPLACES = [
    # ---------------------------------------------------------------- main.dart
    (
        "lib/main.dart",
        "import 'package:PiliPlus/build_config.dart';\n",
        "import 'package:PiliPlus/build_config.dart';\n"
        "import 'package:PiliPlus/guest/guest_mode.dart';\n",
    ),
    (
        "lib/main.dart",
        "    exit(0);\n  }\n"
        "  ScaledWidgetsFlutterBinding.instance.scaleFactor = Pref.uiScale;",
        "    exit(0);\n  }\n"
        "  GuestMode.install();\n"
        "  ScaledWidgetsFlutterBinding.instance.scaleFactor = Pref.uiScale;",
    ),
    # ---------------------------------------------------------------- init.dart
    (
        "lib/http/init.dart",
        "import 'package:PiliPlus/http/api.dart';\n",
        "import 'package:PiliPlus/guest/guest_api.dart';\n"
        "import 'package:PiliPlus/http/api.dart';\n",
    ),
    (
        "lib/http/init.dart",
        "    // 先于其他Interceptor\n",
        "    // 本地游客模式：收藏/关注接口分流到本地数据（必须最先执行）\n"
        "    dio.interceptors.add(GuestInterceptor());\n\n"
        "    // 先于其他Interceptor\n",
    ),
    # ---------------------------------------------------------------- accounts.dart
    (
        "lib/utils/accounts.dart",
        "  static Future<void> refresh() {\n"
        "    for (final a in account.values) {\n"
        "      for (final t in a.type) {\n"
        "        accountMode[t.index] = a;\n"
        "      }\n"
        "    }\n"
        "    return Future.wait(",
        "  static Future<void> refresh() {\n"
        "    for (final a in account.values) {\n"
        "      for (final t in a.type) {\n"
        "        accountMode[t.index] = a;\n"
        "      }\n"
        "    }\n"
        "    // 本地游客模式：无真实账号时注入游客身份，放行收藏/关注 UI\n"
        "    if (accountMode[AccountType.main.index] is AnonymousAccount) {\n"
        "      accountMode[AccountType.main.index] = GuestAccount.instance;\n"
        "    }\n"
        "    return Future.wait(",
    ),
]


def read_text(path: Path) -> str:
    """统一换行符，保证 Windows(macOS CI) 下锚点都能匹配。"""
    return path.read_text(encoding="utf-8").replace("\r\n", "\n")


def write_text(path: Path, text: str) -> None:
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def append_guest_account(path: Path) -> None:
    text = read_text(path)
    if "class GuestAccount extends Account" in text:
        return
    text += """

/// 本地游客账号：让客户端认为「已登录」，但不含任何真实 cookie。
/// mid 与 guest_store.dart 中的 GuestStore.guestMid 保持一致。
final class GuestAccount extends Account {
  GuestAccount._();
  static final GuestAccount instance = GuestAccount._();

  @override
  final bool isLogin = true;

  @override
  final Set<AccountType> type = <AccountType>{AccountType.main};

  /// 跳过 buvidActive 网络请求
  @override
  bool activated = true;

  @override
  final DefaultCookieJar cookieJar = AnonymousAccount().cookieJar;

  @override
  final String? accessKey = null;

  @override
  final String? refresh = null;

  @override
  final int mid = 900000001;

  @override
  final String csrf = '';

  @override
  final Map<String, String> headers = Constants.baseHeaders;

  @override
  final Map<String, String> grpcHeaders = GrpcHeaders.newHeaders();

  @override
  Future<void> delete() => Future.value();

  @override
  Future<void>? onChange() => null;

  @override
  Map<String, dynamic>? toJson() => null;

  @override
  int get hashCode => mid;

  @override
  bool operator ==(Object other) => identical(this, other);
}
"""
    write_text(path, text)
    print("  + lib/utils/accounts/account.dart  追加 GuestAccount")


def main() -> int:
    if len(sys.argv) < 2:
        print("用法: python apply_patch.py <源码根目录>")
        return 2
    root = Path(sys.argv[1]).resolve()
    if not (root / "pubspec.yaml").exists():
        print("错误: 未找到 pubspec.yaml ->", root)
        return 1

    for rel in NEW_FILES:
        src = PATCH_DIR / rel
        dst = root / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(src, dst)
        print("  +", rel)

    for rel, old, new in REPLACES:
        p = root / rel
        text = read_text(p)
        if new in text:
            print("  =", rel, "(已应用)")
            continue
        n = text.count(old)
        if n != 1:
            print(f"错误: {rel} 锚点匹配 {n} 次，源码版本可能不匹配")
            return 1
        write_text(p, text.replace(old, new, 1))
        print("  ~", rel)

    append_guest_account(root / "lib/utils/accounts/account.dart")
    print("\n补丁应用完成:", root)
    return 0


if __name__ == "__main__":
    sys.exit(main())
