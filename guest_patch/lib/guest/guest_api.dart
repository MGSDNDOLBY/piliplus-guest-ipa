import 'package:PiliPlus/guest/guest_store.dart';
import 'package:dio/dio.dart';

/// 本地游客模式的网络分流层。
///
/// 思路：不改动任何业务 UI / Controller，只在 Dio 的最外层拦截
/// 「收藏」「关注」相关的 B 站接口，用本地数据构造标准 JSON 响应直接返回。
/// 上层代码（FavHttp / FollowHttp / 各种 Controller）完全无感知，
/// 仍然按 code == 0 的正常路径解析、刷新状态。
class GuestInterceptor extends Interceptor {
  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final local = GuestApi.handle(options);
    if (local != null) {
      Response<dynamic> ok(dynamic data) =>
          Response<dynamic>(requestOptions: options, statusCode: 200, data: data);
      // 旧版收藏条目只存了展示字段，没有 ugc.firstCid；收藏页点击播放需要它。
      // 先放行（由真实网络拉取视频详情补全）再回包，只影响缺字段的旧条目。
      if (GuestApi.needsEnrich(options, local)) {
        GuestApi.enrichAndRebuild(options, local).then(
          (data) => handler.resolve(ok(data)),
          onError: (_) => handler.resolve(ok(local)),
        );
        return;
      }
      // 关注列表里部分 UP 只有「UP主 <mid>」占位名与空头像（关注时没有其 upMeta），
      // 联网按 mid 补全后回包；失败的 mid 冷却，不阻塞列表。
      if (GuestApi.needsUpEnrich(options, local)) {
        GuestApi.enrichFollows(options, local).then(
          (data) => handler.resolve(ok(data)),
          onError: (_) => handler.resolve(ok(local)),
        );
        return;
      }
      handler.resolve(ok(local));
      return;
    }
    handler.next(options);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    GuestApi.patchNav(response);
    GuestApi.cacheResponse(response.requestOptions.uri.path, response.data);
    handler.next(response);
  }
}

abstract final class GuestApi {
  /// 由 http/init.dart 注入的实现（避免 guest 层直接依赖 Request/dio 单例）：
  /// 用于补全旧收藏条目缺失的 cid/bvid，走真实 /x/web-interface/view 接口。
  static Future<Map<String, dynamic>?> Function(
    String path,
    Map<String, Object?> query,
  )?
  remoteFetcher;

  /// 该收藏条目是否缺少展示字段（标题/封面/时长）或播放依赖字段（bvid/ugc.firstCid）。
  static bool _itemMissing(Map m) {
    final ugc = m['ugc'];
    final cidOk = ugc is Map && _int(ugc['first_cid']) > 0;
    final bvid = m['bvid'];
    final bvidOk = bvid is String && bvid.isNotEmpty;
    final titleOk = !GuestStore.isPlaceholderTitle(m['id'], m['title']);
    final cover = m['cover'];
    final coverOk = cover is String && cover.isNotEmpty;
    final durationOk = _int(m['duration']) > 0;
    return !cidOk || !bvidOk || !titleOk || !coverOk || !durationOk;
  }

  /// 收藏列表里存在缺字段（cid/bvid/标题/封面/时长）的条目时才需要联网补全。
  static bool needsEnrich(RequestOptions o, Map<String, dynamic> local) {
    if (remoteFetcher == null) return false;
    if (o.uri.path != '/x/v3/fav/resource/list') return false;
    final data = local['data'];
    if (data is! Map) return false;
    final medias = data['medias'];
    if (medias is! List) return false;
    for (final m in medias) {
      if (m is Map &&
          _itemMissing(m) &&
          GuestStore.canEnrich(m['id'], m['bvid'])) {
        return true;
      }
    }
    return false;
  }

  /// 联网补全缺失字段的收藏条目（标题/封面/时长/bvid/cid 等），然后重新生成本地列表响应。
  static Future<Map<String, dynamic>> enrichAndRebuild(
    RequestOptions o,
    Map<String, dynamic> local,
  ) async {
    final fetcher = remoteFetcher;
    if (fetcher == null) return local;
    final medias = ((local['data'] as Map?)?['medias'] as List?) ?? const [];
    final todo = <Map<String, Object?>>[];
    final seen = <String>{};
    for (final m in medias) {
      if (m is! Map || !_itemMissing(m)) continue;
      if (!GuestStore.canEnrich(m['id'], m['bvid'])) continue;
      final bvid = m['bvid'];
      Map<String, Object?>? q;
      if (bvid is String && bvid.isNotEmpty) {
        q = <String, Object?>{'bvid': bvid};
      } else if (m['id'] != null) {
        q = <String, Object?>{'aid': '${m['id']}'};
      }
      if (q == null) continue;
      if (seen.add('${q.values.first}')) {
        todo.add(<String, Object?>{
          'id': m['id'],
          'bvid': bvid,
          'q': q,
        });
      }
    }
    for (final t in todo.take(20)) {
      final q = t['q'] as Map<String, Object?>;
      try {
        final raw = await fetcher('/x/web-interface/view', q);
        if (raw != null && raw['code'] == 0 && raw['data'] is Map) {
          GuestStore.cacheVideoMeta(
            Map<String, dynamic>.from(raw['data'] as Map),
          );
          continue;
        }
      } catch (_) {
        // 单个视频失败不阻塞收藏列表展示
      }
      GuestStore.markEnrichAttempt(t['id'], t['bvid']);
    }
    return handle(o) ?? local;
  }

  /// 关注列表中存在缺昵称/头像的条目时才需要联网补全。
  static bool needsUpEnrich(RequestOptions o, Map<String, dynamic> local) {
    if (remoteFetcher == null) return false;
    final path = o.uri.path;
    if (path != '/x/relation/followings' &&
        path != '/x/relation/followings/search') {
      return false;
    }
    final list = ((local['data'] as Map?)?['list'] as List?) ?? const [];
    for (final e in list) {
      if (e is Map &&
          GuestStore.followItemMissing(e) &&
          GuestStore.canEnrich(e['mid'], null)) {
        return true;
      }
    }
    return false;
  }

  /// 按 mid 请求公开 UP 资料补全昵称/头像并回写本地关注列表，再重建响应。
  static Future<Map<String, dynamic>> enrichFollows(
    RequestOptions o,
    Map<String, dynamic> local,
  ) async {
    final fetcher = remoteFetcher;
    if (fetcher == null) return local;
    final list = ((local['data'] as Map?)?['list'] as List?) ?? const [];
    final todo = <Object>[];
    final seen = <String>{};
    for (final e in list) {
      if (e is! Map || !GuestStore.followItemMissing(e)) continue;
      if (!GuestStore.canEnrich(e['mid'], null)) continue;
      if (seen.add('${e['mid']}')) todo.add(e['mid']!);
    }
    await enrichUpInfos(todo);
    return handle(o) ?? local;
  }

  /// 关注动作或关注列表发现缺资料时，后台拉取 /x/space/wbi/acc/info（最多 20 个）。
  static Future<void> enrichUpInfos(Iterable<Object?> mids) async {
    final fetcher = remoteFetcher;
    if (fetcher == null) return;
    int n = 0;
    for (final mid in mids) {
      if (mid == null || n >= 20) break;
      if (!GuestStore.canEnrich(mid, null)) continue;
      n++;
      try {
        final raw = await fetcher('/x/space/wbi/acc/info', {'mid': '$mid'});
        if (raw != null && raw['code'] == 0 && raw['data'] is Map) {
          final info = Map<String, dynamic>.from(raw['data'] as Map);
          if ('${info['name'] ?? info['uname'] ?? ''}'.trim().isNotEmpty ||
              '${info['face'] ?? ''}'.trim().isNotEmpty) {
            GuestStore.cacheUpInfo(<String, dynamic>{
              'mid': info['mid'] ?? mid,
              'name': info['name'] ?? info['uname'],
              'face': info['face'],
              'sign': info['sign'],
            });
            GuestStore.hydrateFollows();
            continue;
          }
        }
      } catch (_) {
        // 单个 UP 失败不阻塞其它条目
      }
      GuestStore.markEnrichAttempt(mid, null);
    }
  }

  static Map<String, dynamic> _wrap([dynamic data]) => <String, dynamic>{
    'code': 0,
    'message': '0',
    'ttl': 1,
    'data': data,
  };

  static Map<String, dynamic> _dataOf(RequestOptions o) {
    final d = o.data;
    if (d is Map) return Map<String, dynamic>.from(d);
    if (d is String && d.isNotEmpty) {
      try {
        return Map<String, dynamic>.from(Uri.splitQueryString(d));
      } catch (_) {}
    }
    return <String, dynamic>{};
  }

  static int _int(Object? v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse('$v') ?? 0;
  }

  static List<Object> _ids(Object? v) =>
      '$v'.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();

  /// 返回 null 表示该请求照常发往 B 站。
  static Map<String, dynamic>? handle(RequestOptions o) {
    GuestStore.init();
    final path = o.uri.path;
    final q = o.queryParameters;
    final d = _dataOf(o);

    switch (path) {
      // ---------------------------------------------------------- 账号身份
      // 注意：/x/web-interface/nav 不能在 onRequest 里拦截！
      // 它同时是 WBI 签名密钥 wbi_img 的来源（WbiSign._getWbiKeys），
      // 伪造响应会让 /x/player/wbi/playurl 等 WBI 接口用空 mixinKey 签名，
      // B 站返回 -403，视频无法播放。改由 onResponse 的 patchNav 只覆盖身份字段。
      case '/x/web-interface/nav/stat':
        return _wrap(<String, dynamic>{
          'following': GuestStore.followingCount,
          'follower': 0,
          'dynamic_count': 0,
        });

      // 视频页的收藏 / 关注状态
      case '/x/web-interface/archive/relation':
        final meta =
            GuestStore.videoMetaByBvid(q['bvid']) ??
            GuestStore.videoMetaByAid(q['aid']);
        final owner = meta?['owner'];
        final upMid = owner is Map ? owner['mid'] : null;
        return _wrap(<String, dynamic>{
          'attention': upMid != null && GuestStore.isFollowing(upMid),
          'favorite': GuestStore.hasFav(q['aid']),
          'season_fav': false,
          'like': false,
          'dislike': false,
          'coin': 0,
        });

      // ---------------------------------------------------------- 收藏夹
      case '/x/v3/fav/folder/created/list-all':
        final list = GuestStore.folders(rid: q['rid'], type: q['type']);
        return _wrap(<String, dynamic>{
          'count': list.length,
          'list': list,
          'has_more': false,
        });

      case '/x/v3/fav/folder/created/list':
        // 只看自己的收藏夹；别人的公开收藏夹仍走网络
        if (q['up_mid'] != null &&
            '${q['up_mid']}' != '${GuestStore.guestMid}') {
          return null;
        }
        final list = GuestStore.folders();
        final pn = _int(q['pn']) == 0 ? 1 : _int(q['pn']);
        final ps = _int(q['ps']) == 0 ? 20 : _int(q['ps']);
        final start = (pn - 1) * ps;
        final end = (start + ps).clamp(0, list.length).toInt();
        return _wrap(<String, dynamic>{
          'count': list.length,
          'list': start >= list.length ? <dynamic>[] : list.sublist(start, end),
          'has_more': end < list.length,
        });

      case '/x/v3/fav/folder/info':
        return _wrap(
          GuestStore.folderInfo(q['media_id'] ?? d['media_id']) ??
              GuestStore.folderInfo(GuestStore.defaultFolderId)!,
        );

      case '/x/v3/fav/folder/add':
      case '/x/v3/fav/folder/edit':
        final isAdd = path.endsWith('/add');
        final info = isAdd
            ? GuestStore.createFolder(
                '${d['title'] ?? '新建收藏夹'}',
                _int(d['privacy']),
                '${d['intro'] ?? ''}',
              )
            : (GuestStore.folderInfo(d['media_id']) ??
                  GuestStore.folderInfo(GuestStore.defaultFolderId)!);
        if (!isAdd) {
          GuestStore.editFolder(
            d['media_id'] ?? GuestStore.defaultFolderId,
            '${d['title'] ?? '收藏夹'}',
            _int(d['privacy']),
            '${d['intro'] ?? ''}',
          );
        }
        return _wrap(info);

      case '/x/v3/fav/folder/del':
        GuestStore.deleteFolders(_ids(d['media_ids'] ?? q['media_ids']));
        return _wrap();

      case '/x/v3/fav/folder/sort':
        // 排序参数形如 "1,2,3"（收藏夹 id 列表）
        final sort = '${d['sort'] ?? ''}';
        if (sort.isNotEmpty) {
          final parts = sort.split(',').map((e) => e.trim()).toList();
          GuestStore.sortFolders(parts);
        }
        return _wrap();

      case '/x/v3/fav/folder/fav':
      case '/x/v3/fav/folder/unfav':
      case '/x/v3/fav/folder/collected/list':
      case '/x/v3/fav/folder/space':
        if (path.endsWith('/collected/list')) {
          return _wrap(<String, dynamic>{
            'count': 0,
            'list': <dynamic>[],
            'has_more': false,
          });
        }
        if (path.endsWith('/space')) {
          return _wrap(<dynamic>[]);
        }
        return _wrap();

      // ---------------------------------------------------------- 收藏内容
      case '/x/v3/fav/resource/list':
        return _wrap(
          GuestStore.folderDetail(
            q['media_id'] ?? GuestStore.defaultFolderId,
            pn: _int(q['pn']) == 0 ? 1 : _int(q['pn']),
            ps: _int(q['ps']) == 0 ? 20 : _int(q['ps']),
            keyword: '${q['keyword'] ?? ''}',
          ),
        );

      case '/x/v3/fav/resource/batch-deal':
        GuestStore.dealFav(
          d['resources'] ?? q['resources'],
          d['add_media_ids'] ?? q['add_media_ids'],
          d['del_media_ids'] ?? q['del_media_ids'],
        );
        return _wrap();

      case '/x/v3/fav/resource/unfav-all':
        GuestStore.unfavAll(d['rid'] ?? q['rid'], d['type'] ?? q['type']);
        return _wrap();

      case '/x/v3/fav/resource/copy':
      case '/x/v3/fav/resource/move':
        GuestStore.copyMoveFav(
          d['src_media_id'],
          d['tar_media_id'],
          d['resources'],
          path.endsWith('/copy'),
        );
        return _wrap();

      case '/x/v3/fav/resource/clean':
        GuestStore.cleanFav(d['media_id'] ?? q['media_id']);
        return _wrap();

      case '/x/v3/fav/resource/sort':
        GuestStore.sortFav(d['media_id'], d['sort']);
        return _wrap();

      // ---------------------------------------------------------- 关注
      case '/x/relation/modify':
        final fid = d['fid'] ?? q['fid'];
        GuestStore.modifyRelation(fid, _int(d['act'] ?? q['act']));
        // 关注时若还没有该 UP 的 upMeta，后台补全，避免关注列表出现占位条目。
        enrichUpInfos(<Object?>[fid]);
        return _wrap();

      case '/x/relation':
        final fid = q['fid'] ?? d['fid'];
        return _wrap(<String, dynamic>{
          'attribute': GuestStore.isFollowing(fid) ? 2 : 0,
          'mtime': 0,
          'tag': <dynamic>[],
          'special': 0,
          'need_attention': false,
        });

      case '/x/relation/followings':
        // 只看自己的关注列表；别人的关注列表仍走网络
        if (q['vmid'] != null && '${q['vmid']}' != '${GuestStore.guestMid}') {
          return null;
        }
        return _wrap(
          GuestStore.followings(
            pn: _int(q['pn']) == 0 ? 1 : _int(q['pn']),
            ps: _int(q['ps']) == 0 ? 20 : _int(q['ps']),
          ),
        );

      case '/x/relation/followings/search':
        return _wrap(
          GuestStore.followings(
            pn: _int(q['pn']) == 0 ? 1 : _int(q['pn']),
            ps: _int(q['ps']) == 0 ? 20 : _int(q['ps']),
            keyword: '${q['keyword'] ?? ''}',
          ),
        );

      case '/x/relation/tags':
        return _wrap(<dynamic>[]);

      case '/x/relation/stat':
        if (q['vmid'] != null && '${q['vmid']}' != '${GuestStore.guestMid}') {
          return null;
        }
        return _wrap(<String, dynamic>{
          'following': GuestStore.followingCount,
          'follower': 0,
          'dynamic_count': 0,
        });

      case '/x/relation/same/followings':
        return _wrap(<String, dynamic>{'list': <dynamic>[], 'total': 0});

      case '/x/relation/tags/create':
      case '/x/relation/tag/create':
      case '/x/relation/tag/update':
      case '/x/relation/tag/del':
      case '/x/relation/tags/update_sort':
      case '/x/relation/tags/addUsers':
      case '/x/relation/tag/special/add':
      case '/x/relation/tag/special/del':
        // 分组功能本地不实现，直接返回成功，避免"未登录"报错打断 UI
        return _wrap();
    }
    return null;
  }

  /// nav 接口必须真实请求：它是 WBI 签名密钥 `wbi_img` 的来源，也会下发 buvid 等风控 cookie。
  ///
  /// 匿名请求 nav 时 B 站返回 `code: -101, message: "账号未登录", data: {isLogin:false,
  /// wbi_img: {...}}`。这里**不整包伪造**，只把响应包装成「已登录的本地游客」：
  /// - 保留真实 data（尤其 `wbi_img`）-> WbiSign 拿到正确 mixinKey，playurl 等 WBI 接口能签名，
  ///   视频可正常播放；
  /// - code 改为 0、isLogin 改为 true -> `UserHttp.userInfo()` 走成功分支，MineController 不会
  ///   因为「账号未登录」调用 `_onLogoutMain()` 把游客账号删掉，收藏/关注门禁持续有效。
  ///
  /// 注意：不能像最初版本那样在 onRequest 里直接 resolve 一份假响应，那样会丢掉 wbi_img，
  /// 导致 /x/player/wbi/playurl 签名失败（-403），视频播不了。
  static void patchNav(Response response) {
    if (response.requestOptions.uri.path != '/x/web-interface/nav') return;
    final body = response.data;
    if (body is! Map) return;
    final raw = body['data'];
    final data = <String, dynamic>{
      if (raw is Map) ...Map<String, dynamic>.from(raw),
    };
    data.addAll(<String, dynamic>{
      'isLogin': true,
      'mid': GuestStore.guestMid,
      'uname': '本地游客',
      'face': '',
      'money': 0,
      'vipStatus': 0,
      'vipType': 0,
      'email_verified': 0,
      'mobile_verified': 0,
      'level_info':
          data['level_info'] ??
          <String, dynamic>{
            'current_level': 6,
            'current_min': 0,
            'current_exp': 28800,
            'next_exp': 28800,
          },
    });
    response.data = <String, dynamic>{
      ...Map<String, dynamic>.from(body),
      'code': 0,
      'message': '0',
      'data': data,
    };
  }

  /// 从公开接口响应中缓存视频 / UP 信息，用于本地收藏卡片与关注列表展示。
  static void cacheResponse(String path, dynamic body) {
    if (body is! Map) return;
    GuestStore.init();
    try {
      final data = body['data'];
      if (data is! Map) return;
      switch (path) {
        // 2.2.2 起视频详情接口换成 WBI 版 /x/web-interface/wbi/view（原 /x/web-interface/view 仍兼容），
        // 不匹配这个 path 就永远缓存不到视频 meta，收藏条目会变成「本地收藏 <aid>」+ 无封面。
        case '/x/web-interface/view':
        case '/x/web-interface/wbi/view':
          final view = data is Map<String, dynamic>
              ? data
              : Map<String, dynamic>.from(data);
          GuestStore.cacheVideoMeta(view);
          break;
        case '/x/web-interface/view/detail':
        case '/x/web-interface/wbi/view/detail':
          final view = data['View'];
          if (view is Map) {
            GuestStore.cacheVideoMeta(Map<String, dynamic>.from(view));
          }
          break;
        case '/x/space/wbi/acc/info':
          final info = Map<String, dynamic>.from(data);
          GuestStore.cacheUpInfo(<String, dynamic>{
            'mid': info['mid'],
            'name': info['name'],
            'face': info['face'],
            'sign': info['sign'],
          });
          // 匿名访问 UP 主页时 is_followed 恒为 false；本地已关注则改写为 true，
          // 否则进入自己关注的 UP 主页仍显示「关注」按钮（看起来像未关注）。
          if (GuestStore.isFollowing(info['mid'] ?? 0)) {
            data['is_followed'] = true;
          }
          break;
        case '/x/web-interface/card':
          final card = data['card'];
          if (card is Map) {
            GuestStore.cacheUpInfo(Map<String, dynamic>.from(card));
            if (GuestStore.isFollowing(card['mid'] ?? 0)) {
              card['following'] = true;
            }
          }
          break;
      }
    } catch (_) {
      // 缓存失败不影响正常请求
    }
  }
}
