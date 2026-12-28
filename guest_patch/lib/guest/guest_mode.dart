import 'package:PiliPlus/guest/guest_store.dart';
import 'package:PiliPlus/models/user/info.dart';
import 'package:PiliPlus/utils/storage.dart';

/// 本地游客模式的启动安装。
abstract final class GuestMode {
  static void install() {
    GuestStore.init();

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
