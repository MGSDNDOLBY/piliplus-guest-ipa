#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""检查本地游客模式补丁是否已完整应用。用法: python verify.py <源码根目录>"""
import sys
from pathlib import Path

CHECKS = [
    ("lib/guest/guest_store.dart", "class GuestStore"),
    # 收藏页点击播放要求条目带 ugc.firstCid（FavDetailController.onViewFav 用 item.ugc!.firstCid!）
    ("lib/guest/guest_store.dart", "first_cid"),
    ("lib/guest/guest_store.dart", "cacheVideoMeta"),
    ("lib/guest/guest_store.dart", "isPlaceholderTitle"),
    ("lib/guest/guest_store.dart", "markEnrichAttempt"),
    # 关注头像/昵称补全与 UP 主页关注状态
    ("lib/guest/guest_store.dart", "hydrateFollows"),
    ("lib/guest/guest_store.dart", "followItemMissing"),
    ("lib/guest/guest_api.dart", "needsUpEnrich"),
    ("lib/guest/guest_api.dart", "enrichUpInfos"),
    ("lib/guest/guest_api.dart", "data['is_followed'] = true"),
    # 2.2.2 视频详情走 WBI 版接口，不缓存 meta 收藏条目就会是占位标题 + 无封面
    ("lib/guest/guest_api.dart", "'/x/web-interface/wbi/view':"),
    ("lib/guest/guest_api.dart", "'/x/web-interface/view':"),
    ("lib/guest/guest_api.dart", "class GuestInterceptor extends Interceptor"),
    ("lib/guest/guest_api.dart", "static void patchNav(Response response)"),
    ("lib/guest/guest_api.dart", "视频可正常播放"),
    ("lib/guest/guest_api.dart", "'code': 0,"),
    ("lib/guest/guest_mode.dart", "abstract final class GuestMode"),
    ("lib/guest/guest_mode.dart", "isRealAccount"),
    ("lib/main.dart", "GuestMode.install();"),
    ("lib/http/init.dart", "dio.interceptors.add(GuestInterceptor());"),
    # 旧收藏条目缺 cid 时联网补全（remoteFetcher 在 init.dart 注入）
    ("lib/http/init.dart", "GuestApi.remoteFetcher ??="),
    ("lib/guest/guest_api.dart", "remoteFetcher"),
    ("lib/utils/accounts.dart", "GuestAccount.instance"),
    ("lib/utils/accounts/account.dart", "final class GuestAccount extends Account"),
    # 匿名 playurl 的 PCDN 地址带端口，换 CDN 主机必须重置 443（2.2.2 起上游已内置）
    ("lib/utils/video_utils.dart", "host: defaultCDNService.host, port: 443"),
    ("lib/utils/video_utils.dart", "port: 443"),
    # WBI 密钥缓存：空密钥不缓存，失败可重试
    ("lib/utils/wbi_sign.dart", "static Future<String> _refreshWbiKeys"),
    ("lib/guest/guest_mode.dart", "GStorage.localCache.get(LocalCacheKey.mixinKey)"),
]

# 回归保护：这两条一旦重新出现，说明 5052/5053 的坑又回来了
FORBIDDEN = [
    # nav 在 onRequest 被整包伪造 -> wbi_img 丢失 -> playurl -403
    ("lib/guest/guest_api.dart", "case '/x/web-interface/nav':"),
    # patchNav 对 code=-101 直接 return -> 游客身份不生效且触发登出
    ("lib/guest/guest_api.dart", "body['code'] != 0"),
    # 换 CDN 主机时保留 PCDN 端口（:8082/:4483）-> 音频流加载超时，播放器卡“加载中...”
    ("lib/utils/video_utils.dart", ".replace(host: defaultCDNService.host ?? CDNService.ali.host)"),
    ("lib/utils/video_utils.dart", "uri.replace(host: defaultCDNService.host)"),
    ("lib/utils/video_utils.dart", ".replace(host: defaultCDNService.host)\n"),
]


def main() -> int:
    root = Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
    ok = True
    for rel, needle in CHECKS:
        p = root / rel
        found = p.exists() and needle in p.read_text(encoding="utf-8")
        print(("  OK   " if found else "  MISS ") + rel + "  ::  " + needle)
        ok = ok and found
    for rel, needle in FORBIDDEN:
        p = root / rel
        bad = p.exists() and needle in p.read_text(encoding="utf-8")
        print(("  OK   " if not bad else "  FORBIDDEN ") + rel + "  ::  " + needle)
        ok = ok and not bad
    print("\n补丁完整" if ok else "\n补丁不完整")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
