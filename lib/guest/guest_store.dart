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

  /// 图片地址统一成 https（详情接口的 pic 有时是 http:// 或 // 开头）。
  static String _picUrl(Object? v) {
    final s = v is String ? v.trim() : '';
    if (s.isEmpty) return '';
    if (s.startsWith('//')) return 'https:$s';
    if (s.startsWith('http://')) return 'https://${s.substring(7)}';
    return s;
  }

  /// 旧版收藏条目只有占位标题「本地收藏 <aid>」或空标题。
  static bool isPlaceholderTitle(Object? id, Object? title) {
    final t = title is String ? title.trim() : '';
    return t.isEmpty || t == '本地收藏 $id';
  }

  /// 是否允许对这条收藏联网补全（失败后 6 小时内不再重试，避免每次打开收藏夹都卡网络）。
  static bool canEnrich(Object? id, Object? bvid) {
    final tried = _data['enrichTried'];
    if (tried is! Map) return true;
    final key = bvid is String && bvid.isNotEmpty ? bvid : 'a$id';
    final at = _asInt(tried[key]);
    return at == 0 ||
        DateTime.now().millisecondsSinceEpoch - at > 6 * 3600 * 1000;
  }

  /// 记录一次失败的联网补全，避免反复请求（成功时不需要调用，条目已有 meta）。
  static void markEnrichAttempt(Object? id, Object? bvid) {
    final tried = (_data['enrichTried'] ??= <String, dynamic>{}) as Map;
    final key = bvid is String && bvid.isNotEmpty ? bvid : 'a$id';
    tried[key] = DateTime.now().millisecondsSinceEpoch;
    _save();
  }

  static void cacheVideoMeta(Map<String, dynamic> view) {
    final meta = _data['videoMeta'] as Map;
    final owner = view['owner'];
    final stat = view['stat'];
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
      'title': '${view['title'] ?? ''}'.trim(),
      'pic': _picUrl(view['pic']),
      'duration': _asInt(view['duration']),
      'desc': '${view['desc'] ?? ''}',
      'cid': cid > 0 ? cid : null,
      'play': stat is Map ? _asInt(stat['view']) : 0,
      'danmaku': stat is Map ? _asInt(stat['danmaku']) : 0,
      'owner': owner is Map
          ? <String, dynamic>{
              'mid': owner['mid'],
              'name': owner['name'],
              'face': _picUrl(owner['face']),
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
        'face': _picUrl(owner['face']),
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
    final title = meta?['title'];
    return <String, dynamic>{
      'id': _asInt(rid),
      'type': type,
      'title': title is String && title.trim().isNotEmpty
          ? title.trim()
          : '本地收藏 $rid',
      'cover': _picUrl(meta?['pic']),
      'intro': '${meta?['desc'] ?? ''}',
      'duration': _asInt(meta?['duration']),
      'upper': owner is Map
          ? <String, dynamic>{
              'mid': owner['mid'],
              'name': owner['name'],
              'face': _picUrl(owner['face']),
            }
          : <String, dynamic>{'mid': 0, 'name': '', 'face': ''},
      'attr': 0,
      'cnt_info': <String, dynamic>{
        'play': _asInt(meta?['play']),
        'danmaku': _asInt(meta?['danmaku']),
      },
      'fav_time': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'bvid': meta?['bvid'],
      if (cid > 0)
        'ugc': <String, dynamic>{'first_cid': cid},
    };
  }

  /// 用缓存的视频元信息补全收藏条目：bvid / ugc.firstCid（点击播放依赖）、
  /// 标题 / 封面 / 时长 / UP 主 / 播放弹幕数（旧条目只有「本地收藏 <aid>」占位和空封面）。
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

      final title = '${meta['title'] ?? ''}'.trim();
      if (title.isNotEmpty && isPlaceholderTitle(item['id'], item['title'])) {
        item['title'] = title;
        changed = true;
      }

      final pic = _picUrl(meta['pic']);
      if (pic.isNotEmpty &&
          (item['cover'] == null || '${item['cover']}'.trim().isEmpty)) {
        item['cover'] = pic;
        changed = true;
      }

      final duration = _asInt(meta['duration']);
      if (duration > 0 && _asInt(item['duration']) != duration) {
        item['duration'] = duration;
        changed = true;
      }

      final desc = '${meta['desc'] ?? ''}'.trim();
      if (desc.isNotEmpty &&
          desc != '-' &&
          (item['intro'] == null || '${item['intro']}'.trim().isEmpty)) {
        item['intro'] = desc;
        changed = true;
      }

      final owner = meta['owner'];
      if (owner is Map) {
        final mid = _asInt(owner['mid']);
        final name = '${owner['name'] ?? ''}'.trim();
        final face = _picUrl(owner['face']);
        final upper = item['upper'];
        final upperMid = upper is Map ? _asInt(upper['mid']) : 0;
        final upperName = upper is Map ? '${upper['name'] ?? ''}'.trim() : '';
        final upperFace = upper is Map ? '${upper['face'] ?? ''}'.trim() : '';
        if (mid > 0 &&
            (upperMid == 0 || upperName.isEmpty || upperFace.isEmpty)) {
          item['upper'] = <String, dynamic>{
            'mid': mid,
            'name': upperName.isNotEmpty ? upperName : name,
            'face': upperFace.isNotEmpty ? upperFace : face,
          };
          changed = true;
        }
      }

      final play = _asInt(meta['play']);
      final danmaku = _asInt(meta['danmaku']);
      final cnt = item['cnt_info'];
      final oldPlay = cnt is Map ? _asInt(cnt['play']) : 0;
      final oldDm = cnt is Map ? _asInt(cnt['danmaku']) : 0;
      final newPlay = play > 0 ? play : oldPlay;
      final newDm = danmaku > 0 ? danmaku : oldDm;
      if (newPlay != oldPlay || newDm != oldDm) {
        item['cnt_info'] = <String, dynamic>{
          'play': newPlay,
          'danmaku': newDm,
        };
        changed = true;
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
    if (mid == null || _asInt(mid) == 0) return;
    final meta = _data['upMeta'] as Map;
    final old = meta['$mid'] as Map?;
    final name = '${up['name'] ?? up['uname'] ?? ''}'.trim();
    final face = _picUrl(up['face']);
    final sign = '${up['sign'] ?? up['signature'] ?? ''}'.trim();
    meta['$mid'] = <String, dynamic>{
      'mid': _asInt(mid),
      'name': name.isNotEmpty ? name : '${old?['name'] ?? ''}',
      'face': face.isNotEmpty ? face : '${old?['face'] ?? ''}',
      'sign': sign.isNotEmpty ? sign : '${old?['sign'] ?? ''}',
    };
    // upMeta 可能晚于关注动作到达（例如先点关注、后打开视频详情页），
    // 同步回填已关注的条目，避免关注列表里长期显示「UP主 <mid>」和空头像。
    hydrateFollows();
    _save();
  }

  static Map<String, dynamic>? upInfo(Object mid) =>
      (_data['upMeta'] as Map)['$mid'] as Map<String, dynamic>?;

  /// 关注条目是否缺少真实昵称 / 头像（占位名或空头像）。
  static bool followItemMissing(Map e) {
    final uname = '${e['uname'] ?? ''}'.trim();
    final face = '${e['face'] ?? ''}'.trim();
    return uname.isEmpty ||
        uname == 'UP主 ${e['mid']}' ||
        uname.startsWith('UP主 ') ||
        face.isEmpty;
  }

  /// 用 upMeta 回填关注列表条目的昵称 / 头像 / 签名并落盘。
  static void hydrateFollows() {
    bool changed = false;
    for (final e in _follows) {
      if (e is! Map) continue;
      final meta = upInfo(e['mid']);
      if (meta == null) continue;
      final name = '${meta['name'] ?? ''}'.trim();
      final face = _picUrl(meta['face']);
      final sign = '${meta['sign'] ?? ''}'.trim();
      final uname = '${e['uname'] ?? ''}'.trim();
      final placeholder = uname.isEmpty ||
          uname == 'UP主 ${e['mid']}' ||
          uname.startsWith('UP主 ');
      if (name.isNotEmpty && placeholder) {
        e['uname'] = name;
        changed = true;
      }
      if (face.isNotEmpty && '${e['face'] ?? ''}'.trim() != face) {
        e['face'] = face;
        changed = true;
      }
      if (sign.isNotEmpty && '${e['sign'] ?? ''}'.trim().isEmpty) {
        e['sign'] = sign;
        changed = true;
      }
    }
    if (changed) _save();
  }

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
          'face': _picUrl(up['face']),
          'sign': up['sign'] ?? '',
          'attribute': act == 3 ? 1 : 2,
          'official_verify': <String, dynamic>{'type': -1, 'desc': ''},
          'mtime': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        });
        hydrateFollows();
      }
    }
    _save();
  }

  static Map<String, dynamic> followings({
    int pn = 1,
    int ps = 20,
    String? keyword,
  }) {
    hydrateFollows();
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
