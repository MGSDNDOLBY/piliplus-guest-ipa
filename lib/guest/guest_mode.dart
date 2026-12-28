import 'package:PiliPlus/guest/guest_store.dart';
import 'package:PiliPlus/models/user/info.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';

/// 本地游客模式的启动安装。
abstract final class GuestMode {
  static void install() {
    GuestStore.init();

    // 旧版本（nav 被伪造成不含 wbi_img）可能把空 mixinKey 写进 localCache，
    // 同一天内 WbiSign 会直接复用该空密钥，playurl 等 WBI 接口全部 -403。
    // 这里清掉无效缓存，让启动后重新用真实 nav 计算 mixinKey。
    final cachedKey = GStorage.localCache.get(LocalCacheKey.mixinKey);
    if (cachedKey is! String || cachedKey.isEmpty) {
      GStorage.localCache.delete(LocalCacheKey.mixinKey);
      GStorage.localCache.delete(LocalCacheKey.timeStamp);
    }

    // AccountService / MineController 只根据 userInfoCache 判断登录态，
    // 这里放一份纯本地的假资料，让所有 UI 门禁放行。
    // - 若缓存是真实账号（isLogin 且 mid 不是游客 mid），保留不动；
    // - 若缓存缺失、为空壳或就是游客自己的，统一重置成干净的游客资料，
    //   避免旧版本留下的脏缓存让界面仍显示“未登录”。
    final cached = GStorage.userInfo.get('userInfoCache');
    final bool isRealAccount =
        cached != null &&
        cached.isLogin == true &&
        cached.mid != null &&
        cached.mid != GuestStore.guestMid;
    if (!isRealAccount) {
      GStorage.userInfo.put(
        'userInfoCache',
        UserInfoData(
          isLogin: true,
          mid: GuestStore.guestMid,
          uname: '本地游客',
          face: '',
          money: 0,
        ),
      );
    }
  }
}
