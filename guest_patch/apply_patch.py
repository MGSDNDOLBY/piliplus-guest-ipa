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
    # ---------------------------------------------------------------- WBI 缓存健壮性
    (
        'lib/utils/wbi_sign.dart',
        '      _localCache.put(LocalCacheKey.mixinKey, mixinKey);\n\n      return mixinKey;\n',
        "      // 空密钥（nav 异常/被降级）不写入缓存，避免当天后续请求都拿空密钥签名。\n      if (mixinKey.isEmpty) return '';\n\n      _localCache.put(LocalCacheKey.mixinKey, mixinKey);\n\n      return mixinKey;\n",
    ),
    (
        'lib/utils/wbi_sign.dart',
        '  static FutureOr<String> getWbiKeys() {\n    final nowDate = DateTime.now();\n    if (DateTime.fromMillisecondsSinceEpoch(\n          _localCache.get(LocalCacheKey.timeStamp, defaultValue: 0) as int,\n        ).day ==\n        nowDate.day) {\n      final String? mixinKey = _localCache.get(LocalCacheKey.mixinKey);\n      if (mixinKey != null) return mixinKey;\n      return _future ??= _getWbiKeys();\n    } else {\n      return _future = _localCache\n          .put(LocalCacheKey.timeStamp, nowDate.millisecondsSinceEpoch)\n          .then((_) => _getWbiKeys());\n    }\n  }\n',
        '  static Future<String> _refreshWbiKeys(int timestamp) async {\n    try {\n      final mixinKey = await _getWbiKeys();\n      // 只有拿到有效密钥才记录日期，否则下次调用还能重试，不把空/旧密钥锁死一整天\n      if (mixinKey.isNotEmpty) {\n        await _localCache.put(LocalCacheKey.timeStamp, timestamp);\n      }\n      return mixinKey;\n    } finally {\n      _future = null;\n    }\n  }\n\n  static FutureOr<String> getWbiKeys() {\n    final nowDate = DateTime.now();\n    if (DateTime.fromMillisecondsSinceEpoch(\n          _localCache.get(LocalCacheKey.timeStamp, defaultValue: 0) as int,\n        ).day ==\n        nowDate.day) {\n      final String? mixinKey = _localCache.get(LocalCacheKey.mixinKey);\n      if (mixinKey != null && mixinKey.isNotEmpty) return mixinKey;\n      return _future ??= _refreshWbiKeys(nowDate.millisecondsSinceEpoch);\n    } else {\n      return _future = _refreshWbiKeys(nowDate.millisecondsSinceEpoch);\n    }\n  }\n',
    ),
    # ---------------------------------------------------------------- 匿名 CDN 端口修复
    (
        'lib/utils/video_utils.dart',
        '  static String getCdnUrl(\n',
        "  /// 切换 CDN 主机时同时重置端口。\n  ///\n  /// 匿名（未登录）playurl 返回的地址经常带在 PCDN 节点端口上，例如\n  /// `https://xxx.mcdn.bilivideo.cn:8082/v1/resource/...` 或\n  /// `https://xxx.edge.xxx.cn:4483/upgcxcode/...`。\n  /// `Uri.replace(host: ...)` 会保留原端口，换成 upos 官方节点后 4483/8082 不通，\n  /// 播放器一直卡在「加载中...」。这里统一改为标准端口。\n  static Uri _rewriteHost(Uri uri, String host) => uri.replace(\n    host: host,\n    port: uri.scheme == 'https' ? 443 : 80,\n  );\n\n  static String getCdnUrl(\n",
    ),
    (
        'lib/utils/video_utils.dart',
        '          return uri.replace(host: defaultCDNService.host).toString();\n',
        '          return _rewriteHost(uri, defaultCDNService.host!).toString();\n',
    ),
    (
        'lib/utils/video_utils.dart',
        '        : Uri.parse(mcdnUpgcxcode)\n              .replace(host: defaultCDNService.host ?? CDNService.ali.host)\n              .toString();',
        '        : _rewriteHost(\n            Uri.parse(mcdnUpgcxcode),\n            defaultCDNService.host ?? CDNService.ali.host!,\n          ).toString();',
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
