import 'package:PiliPlus/guest/guest_store.dart';
import 'package:PiliPlus/models/user/info.dart';
import 'package:PiliPlus/utils/storage.dart';

/// 本地游客模式的启动安装。
abstract final class GuestMode {
  static void install() {
    GuestStore.init();

    // AccountService 只根据 userInfoCache 判断登录态，
    // 这里放一份纯本地的假资料，让所有 UI 门禁放行。
    final cached = GStorage.userInfo.get('userInfoCache');
    if (cached == null) {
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
