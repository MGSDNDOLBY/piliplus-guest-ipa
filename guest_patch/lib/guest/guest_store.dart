import 'dart:convert';

import 'package:PiliPlus/utils/storage.dart';

/// 本地游客数据仓库。
///
/// 所有收藏 / 关注数据以一份 JSON 存放在 Hive 的 localCache box 中，
/// 不写入任何网络请求，也不依赖任何 B 站账号。
/// 之所以用 JSON 字符串而不是 Hive 对象，是为了不注册新的 TypeAdapter，
/// 从而不改动 GStorage.regAdapter()、不产生 .g.dart 生成代码。
abstract final class GuestStore {
  /// 伪造的游客 mid。仅用于本地接口的查询参数匹配，绝不会发给 B 站。
  static const int guestMid = 900000001;

  /// 默认收藏夹 id。
  static const int defaultFolderId = 1;

  static const String storageKey = 'piliplus_guest_mode_v1';

  static Map<String, dynamic> _data = <String, dynamic>{};
  static bool _inited = false;

  static void init() {
    if (_inited) return;
    final raw = GStorage.localCache.get(storageKey);
    if (raw is String && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          _data = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {
        _data = <String, dynamic>{};
      }
    }
    _data.putIfAbsent('folders', () => <dynamic>[_defaultFolder()]);
    _data.putIfAbsent('items', () => <String, dynamic>{});
    _data.putIfAbsent('follows', () => <dynamic>[]);
    _data.putIfAbsent('videoMeta', () => <String, dynamic>{});
    _data.putIfAbsent('upMeta', () => <String, dynamic>{});
    _inited = true;
    _save();
  }

  static void _save() {
    GStorage.localCache.put(storageKey, jsonEncode(_data));
  }

  static Map<String, dynamic> _defaultFolder() => <String, dynamic>{
    'id': defaultFolderId,
    'fid': 0,
    'mid': guestMid,
    'attr': 0,
    'title': '默认收藏夹',
    'cover': '',
    'intro': '',
    'media_count': 0,
    'upper': <String, dynamic>{'mid': guestMid, 'name': '本地游客', 'face': ''},
  };

  // ---------------------------------------------------------------- folders

  static List<dynamic> get _folders => _data['folders'] as List<dynamic>;

  static List<dynamic> _folderItems(Object folderId) {
    final items = _data['items'] as Map;
    return items.putIfAbsent('$folderId', () => <dynamic>[]) as List<dynamic>;
  }

  static int _folderCount(Object folderId) => _folderItems(folderId).length;

  static Map<String, dynamic> folderJson(
    Map folder, {
    int? favState,
    bool withUpper = true,
  }) {
    final id = folder['id'];
    return <String, dynamic>{
      'id': id,
      'fid': folder['fid'] ?? 0,
      'mid': folder['mid'] ?? guestMid,
      'attr': folder['attr'] ?? 0,
      'title': folder['title'] ?? '',
      'cover': folder['cover'] ?? '',
      'intro': folder['intro'] ?? '',
      'fav_state': favState ?? 0,
      'media_count': _folderCount(id),
      if (withUpper) 'upper': folder['upper'],
    };
  }

  /// 收藏夹列表。rid/type 给定时附带 fav_state（供收藏面板勾选）。
  static List<dynamic> folders({Object? rid, Object? type}) {
    final res = <dynamic>[];
    for (final f in _folders) {
      final folder = Map<String, dynamic>.from(f as Map);
      int state = 0;
      if (rid != null) {
        state =
            _folderItems(
              folder['id'],
            ).any((e) => '${(e as Map)['id']}' == '$rid')
            ? 1
            : 0;
      }
      res.add(folderJson(folder, favState: state));
    }
    return res;
  }

  static Map<String, dynamic>? folderInfo(Object id) {
    for (final f in _folders) {
      final folder = Map<String, dynamic>.from(f as Map);
      if ('${folder['id']}' == '$id') {
        return folderJson(folder);
      }
    }
    return null;
  }

  static Map<String, dynamic> createFolder(
    String title,
    int privacy,
    String intro,
  ) {
    int maxId = defaultFolderId;
    for (final f in _folders) {
      final id = (f as Map)['id'];
      if (id is int && id > maxId) maxId = id;
    }
    final folder = <String, dynamic>{
      'id': maxId + 1,
      'fid': 0,
      'mid': guestMid,
      'attr': privacy == 1 ? 1 : 0,
      'title': title,
      'cover': '',
      'intro': intro,
      'media_count': 0,
      'upper': <String, dynamic>{'mid': guestMid, 'name': '本地游客', 'face': ''},
    };
    _folders.add(folder);
    _save();
    return folderJson(folder);
  }

  static void editFolder(Object id, String title, int privacy, String intro) {
    for (final f in _folders) {
      final folder = f as Map;
      if ('${folder['id']}' == '$id') {
        folder['title'] = title;
        folder['intro'] = intro;
        folder['attr'] = privacy == 1 ? 1 : 0;
        break;
      }
    }
    _save();
  }

  static void deleteFolders(List<Object> ids) {
    _folders.removeWhere((f) => ids.contains('${(f as Map)['id']}'));
    final items = _data['items'] as Map;
    for (final id in ids) {
      items.remove('$id');
    }
    if (_folders.isEmpty) _folders.add(_defaultFolder());
    _save();
  }

  static void sortFolders(List<Object> ids) {
    final order = <String, int>{
      for (var i = 0; i < ids.length; i++) '${ids[i]}': i,
    };
    _folders.sort(
      (a, b) => (order['${(a as Map)['id']}'] ?? 999).compareTo(
        order['${(b as Map)['id']}'] ?? 999,
      ),
    );
    _save();
  }

  // ---------------------------------------------------------------- fav items

  static int _asInt(Object? v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse('$v') ?? 0;
  }

  static void cacheVideoMeta(Map<String, dynamic> view) {
    final meta = _data['videoMeta'] as Map;
    final owner = view['owner'];
    // 收藏页点击播放依赖 item.ugc.firstCid（FavDetailController.onViewFav 直接
    // 用 item.ugc!.firstCid!），缺失会直接抛异常导致「收藏了但点不开」。
    int cid = _asInt(view['cid']);
    if (cid <= 0 && view['pages'] is List && (view['pages'] as List).isNotEmpty) {
      final page = (view['pages'] as List).first;
      if (page is Map) cid = _asInt(page['cid']);
    }
    final m = <String, dynamic>{
      'aid': view['aid'],
      'bvid': view['bvid'],
      'title': view['title'] ?? '',
      'pic': view['pic'] ?? '',
      'duration': view['duration'] ?? 0,
      'desc': view['desc'] ?? '',
      'cid': cid > 0 ? cid : null,
      'owner': owner is Map
          ? <String, dynamic>{
              'mid': owner['mid'],
              'name': owner['name'],
              'face': owner['face'],
            }
          : null,
    };
    if (view['aid'] != null) meta['aid_${view['aid']}'] = m;
    if (view['bvid'] != null) meta['bvid_${view['bvid']}'] = m;
    // 顺带缓存 UP 信息，供关注列表展示
    if (owner is Map && owner['mid'] != null) {
      cacheUpInfo(<String, dynamic>{
        'mid': owner['mid'],
        'name': owner['name'] ?? '',
        'face': owner['face'] ?? '',
        'sign': '',
      });
    }
    _save();
  }

  static Map<String, dynamic>? videoMetaByAid(Object? aid) => aid == null
      ? null
      : (_data['videoMeta'] as Map)['aid_$aid'] as Map<String, dynamic>?;

  static Map<String, dynamic>? videoMetaByBvid(Object? bvid) => bvid == null
      ? null
      : (_data['videoMeta'] as Map)['bvid_$bvid'] as Map<String, dynamic>?;

  static Map<String, dynamic> _itemFromMeta(
    Object rid,
    int type,
    Map<String, dynamic>? meta,
  ) {
    final owner = meta?['owner'];
    final cid = _asInt(meta?['cid']);
    return <String, dynamic>{
      'id': _asInt(rid),
      'type': type,
      'title': meta?['title'] ?? '本地收藏 $rid',
      'cover': meta?['pic'] ?? '',
      'intro': meta?['desc'] ?? '',
      'duration': meta?['duration'] ?? 0,
      'upper': owner is Map
          ? <String, dynamic>{
              'mid': owner['mid'],
              'name': owner['name'],
              'face': owner['face'],
            }
          : <String, dynamic>{'mid': 0, 'name': '', 'face': ''},
      'attr': 0,
      'cnt_info': <String, dynamic>{'play': 0, 'danmaku': 0},
      'fav_time': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'bvid': meta?['bvid'],
      if (cid > 0)
        'ugc': <String, dynamic>{'first_cid': cid},
    };
  }

  /// 用缓存的视频元信息补全收藏条目缺失的 bvid / ugc.firstCid。
  /// 旧版本只存了 title/cover 等展示字段，没有 cid，导致收藏页点击播放时
  /// onViewFav 里 `item.ugc!.firstCid!` 空指针、无法播放；打开收藏夹时补全并回写。
  static void _hydrateFolderItems(List<dynamic> raw) {
    bool changed = false;
    for (final e in raw) {
      if (e is! Map) continue;
      final item = e;
      final meta =
          videoMetaByAid(item['id']) ??
          (item['bvid'] != null ? videoMetaByBvid(item['bvid']) : null);
      if (meta == null) continue;
      final bvid = meta['bvid'];
      if ((item['bvid'] == null || '${item['bvid']}'.isEmpty) &&
          bvid is String &&
          bvid.isNotEmpty) {
        item['bvid'] = bvid;
        changed = true;
      }
      final cid = _asInt(meta['cid']);
      if (cid > 0) {
        final ugc = item['ugc'];
        if (ugc is! Map || _asInt(ugc['first_cid']) != cid) {
          item['ugc'] = <String, dynamic>{'first_cid': cid};
          changed = true;
        }
      }
    }
    if (changed) _save();
  }

  /// /x/v3/fav/resource/batch-deal
  static void dealFav(Object? resources, Object? addIds, Object? delIds) {
    final parts = '$resources'.split(':');
    final rid = _asInt(parts.isNotEmpty ? parts[0] : 0);
    final type = parts.length > 1 ? _asInt(parts[1]) : 2;
    if (rid == 0) return;
    final meta = videoMetaByAid(rid);
    final item = _itemFromMeta(rid, type, meta);

    void addTo(String id) {
      final list = _folderItems(id);
      if (!list.any((e) => _asInt((e as Map)['id']) == rid)) {
        list.insert(0, item);
      }
    }

    void delFrom(String id) {
      _folderItems(id).removeWhere((e) => _asInt((e as Map)['id']) == rid);
    }

    for (final id in '$addIds'.split(',')) {
      if (id.trim().isNotEmpty) addTo(id.trim());
    }
    for (final id in '$delIds'.split(',')) {
      if (id.trim().isNotEmpty) delFrom(id.trim());
    }
    _save();
  }

  static void unfavAll(Object rid, Object type) {
    final items = _data['items'] as Map;
    for (final key in items.keys) {
      (items[key] as List).removeWhere((e) => '${(e as Map)['id']}' == '$rid');
    }
    _save();
  }

  static void copyMoveFav(
    Object? srcId,
    Object? tarId,
    Object? resources,
    bool isCopy,
  ) {
    final rid = _asInt('$resources'.split(':').first);
    final src = _folderItems(srcId ?? defaultFolderId);
    final tar = _folderItems(tarId ?? defaultFolderId);
    final found = src.where((e) => _asInt((e as Map)['id']) == rid).toList();
    for (final e in found) {
      if (!tar.any((x) => _asInt((x as Map)['id']) == rid)) {
        tar.insert(0, Map<String, dynamic>.from(e as Map));
      }
    }
    if (!isCopy) {
      src.removeWhere((e) => _asInt((e as Map)['id']) == rid);
    }
    _save();
  }

  static void cleanFav(Object folderId) {
    _folderItems(folderId).clear();
    _save();
  }

  static void sortFav(Object folderId, Object? resources) {
    final list = _folderItems(folderId);
    final rid = _asInt('$resources'.split(':').first);
    final idx = list.indexWhere((e) => _asInt((e as Map)['id']) == rid);
    if (idx > 0) {
      list.insert(0, list.removeAt(idx));
      _save();
    }
  }

  static bool hasFav(Object? rid) {
    if (rid == null) return false;
    final items = _data['items'] as Map;
    for (final key in items.keys) {
      if ((items[key] as List).any((e) => '${(e as Map)['id']}' == '$rid')) {
        return true;
      }
    }
    return false;
  }

  static Map<String, dynamic> folderDetail(
    Object folderId, {
    int pn = 1,
    int ps = 20,
    String keyword = '',
  }) {
    final raw = _folderItems(folderId);
    _hydrateFolderItems(raw);
    final all = raw
        .where(
          (e) => keyword.isEmpty || '${(e as Map)['title']}'.contains(keyword),
        )
        .toList();
    final start = (pn - 1) * ps;
    final end = (start + ps).clamp(0, all.length).toInt();
    final medias = start >= all.length ? <dynamic>[] : all.sublist(start, end);
    return <String, dynamic>{
      'info': folderInfo(folderId) ?? folderJson(_defaultFolder()),
      'medias': medias,
      'has_more': end < all.length,
    };
  }

  // ---------------------------------------------------------------- follows

  static List<dynamic> get _follows => _data['follows'] as List<dynamic>;

  static void cacheUpInfo(Map<String, dynamic> up) {
    final mid = up['mid'];
    if (mid == null) return;
    final meta = _data['upMeta'] as Map;
    final name = up['name'] ?? up['uname'] ?? '';
    final face = up['face'] ?? '';
    final sign = up['sign'] ?? up['signature'] ?? '';
    meta['$mid'] = <String, dynamic>{
      'mid': _asInt(mid),
      'name': name,
      'face': face,
      'sign': sign,
    };
    _save();
  }

  static Map<String, dynamic>? upInfo(Object mid) =>
      (_data['upMeta'] as Map)['$mid'] as Map<String, dynamic>?;

  static bool isFollowing(Object mid) =>
      _follows.any((e) => '${(e as Map)['mid']}' == '$mid');

  static void modifyRelation(Object fid, int act) {
    final mid = _asInt(fid);
    if (mid == 0) return;
    // act: 1 关注, 2 取关, 3 悄悄关注, 5 拉黑, 6 取消拉黑
    if (act == 2) {
      _follows.removeWhere((e) => '${(e as Map)['mid']}' == '$mid');
    } else if (act == 1 || act == 3) {
      if (!isFollowing(mid)) {
        final up =
            upInfo(mid) ??
            <String, dynamic>{
              'mid': mid,
              'name': 'UP主 $mid',
              'face': '',
              'sign': '',
            };
        _follows.insert(0, <String, dynamic>{
          'mid': mid,
          'uname': up['name'] ?? '',
          'face': up['face'] ?? '',
          'sign': up['sign'] ?? '',
          'attribute': act == 3 ? 1 : 2,
          'official_verify': <String, dynamic>{'type': -1, 'desc': ''},
          'mtime': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        });
      }
    }
    _save();
  }

  static Map<String, dynamic> followings({
    int pn = 1,
    int ps = 20,
    String? keyword,
  }) {
    var list = _follows;
    if (keyword != null && keyword.isNotEmpty) {
      list = list
          .where((e) => '${(e as Map)['uname']}'.contains(keyword))
          .toList();
    }
    final start = (pn - 1) * ps;
    final end = (start + ps).clamp(0, list.length).toInt();
    return <String, dynamic>{
      'list': start >= list.length ? <dynamic>[] : list.sublist(start, end),
      'total': list.length,
    };
  }

  static int get followingCount => _follows.length;
}
