import 'dart:async';

import 'package:PiliPlus/common/widgets/dialog/dialog.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/user.dart';
import 'package:PiliPlus/models_new/history/data.dart';
import 'package:PiliPlus/models_new/history/list.dart';
import 'package:PiliPlus/models_new/history/tab.dart';
import 'package:PiliPlus/pages/common/multi_select/multi_select_controller.dart';
import 'package:PiliPlus/pages/history/base_controller.dart';
import 'package:PiliPlus/services/local_history/local_history.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/extension/scroll_controller_ext.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 观看记录读取本地记录，云端记录由 [localHistory] 同步到本地，删除仍先删云端
class HistoryController
    extends MultiSelectController<HistoryData, HistoryItemModel>
    with GetSingleTickerProviderStateMixin {
  HistoryController(this.type);

  late final baseCtr = Get.put(HistoryBaseController());

  Account get account => baseCtr.account;

  final String? type;
  TabController? tabController;
  late RxList<HistoryTab> tabs = <HistoryTab>[].obs;

  static const _pageSize = 20;
  static final _tabs = [
    HistoryTab(type: 'archive', name: '视频'),
    HistoryTab(type: 'live', name: '直播'),
    HistoryTab(type: 'article', name: '专栏'),
  ];

  Worker? _listWorker;
  bool _syncOnRefresh = true;

  @override
  RxInt get rxCount => baseCtr.checkedCount;

  @override
  RxBool get enableMultiSelect => baseCtr.enableMultiSelect;

  @override
  void onInit() {
    super.onInit();
    _listWorker = ever(baseCtr.listRevision, (_) {
      if (enableMultiSelect.value) handleSelect();
      onReload();
    });
    historyStatus();
    // 打开观看记录时同步一次云端，正在同步时沿用当前同步
    if (type == null &&
        account.mid != 0 &&
        !localHistory.sessionState.isSyncing.value) {
      unawaited(localHistory.startSync(accountMid: account.mid));
    }
    queryData();
  }

  /// 下拉刷新重新同步云端，重载只重读本地记录
  @override
  Future<void> onRefresh() {
    if (_syncOnRefresh) {
      if (!baseCtr.isDefaultQuery) {
        // 筛选会遮住同步按时间倒序写入的记录
        baseCtr.resetQuery();
      }
      unawaited(localHistory.startSync(accountMid: account.mid));
    }
    _syncOnRefresh = true;
    return super.onRefresh();
  }

  @override
  List<HistoryItemModel>? getDataList(HistoryData response) {
    return response.list;
  }

  @override
  bool customHandleResponse(bool isRefresh, Success<HistoryData> response) {
    final data = response.response;
    isEnd = (data.list?.length ?? 0) < _pageSize;

    if (isRefresh && type == null) {
      final tab = data.tab;
      if (tabs.isEmpty && tab != null && tab.isNotEmpty) {
        tabs.value = tab;
        tabController = TabController(length: tab.length + 1, vsync: this);
      }
    }

    return false;
  }

  // 观看历史暂停状态
  Future<void> historyStatus() async {
    final res = await UserHttp.historyStatus(account: account);
    if (res case Success(:final response)) {
      baseCtr.pauseStatus.value = response;
      GStorage.localCache.put(LocalCacheKey.historyPause, response);
    } else {
      res.toast();
    }
  }

  // 删除某条历史记录
  void delHistory(HistoryItemModel item) {
    _onDelete({item});
  }

  // 删除已看历史记录
  void onDelViewedHistory() {
    final viewedList = loadingState.value.dataOrNull
        ?.where((e) => e.progress == -1)
        .toSet();
    if (viewedList != null && viewedList.isNotEmpty) {
      _onDelete(viewedList);
    } else {
      SmartDialog.showToast('无已看记录');
    }
  }

  Future<void> _onDelete(Set<HistoryItemModel> removeList) async {
    SmartDialog.showLoading(msg: '请求中');
    final res = await localHistory.deleteItems(
      accountMid: account.mid,
      items: removeList,
    );
    SmartDialog.dismiss();
    if (res.isSuccess) {
      afterDelete(removeList);
      SmartDialog.showToast('已删除');
    } else {
      res.toast();
    }
  }

  // 删除选中的记录
  @override
  void onRemove() {
    showConfirmDialog(
      context: Get.context!,
      title: const Text('提示'),
      content: const Text('确认删除所选历史记录吗？'),
      onConfirm: () => _onDelete(allChecked.toSet()),
    );
  }

  @override
  Future<LoadingState<HistoryData>> customGetData() async {
    final mid = account.mid;
    if (mid == 0) return const Error('请先登录');

    final isRefresh = page == 1;
    if (isRefresh) await _awaitFirstPage(mid);

    final items = localHistory.loadPage(
      accountMid: mid,
      offset: isRefresh ? 0 : (loadingState.value.dataOrNull?.length ?? 0),
      limit: _pageSize,
      type: type,
      sortOrder: baseCtr.sortOrder.value,
      filterFrom: baseCtr.filterFrom,
      filterTo: baseCtr.filterTo,
    );
    if (isRefresh &&
        items.isEmpty &&
        localHistory.sessionState.syncFailed.value) {
      return const Error('同步失败，请重试');
    }
    if (baseCtr.isDefaultQuery) _confirmSources(items);
    return Success(
      HistoryData(tab: type == null ? _tabs : null, list: items),
    );
  }

  /// 等待同步写入第一页，本次会话还没同步过就开始同步；同步失败或取消也会结束等待
  Future<void> _awaitFirstPage(int mid) async {
    final state = localHistory.sessionState;
    if (state.hasFirstPage.value) return;

    final done = Completer<void>();
    void release() {
      if (!done.isCompleted) done.complete();
    }

    final workers = [
      ever(state.hasFirstPage, (ready) => ready ? release() : null),
      ever(state.isSyncing, (syncing) => syncing ? null : release()),
    ];
    if (!state.isSyncing.value) {
      unawaited(localHistory.startSync(accountMid: mid));
    }
    try {
      await done.future;
    } finally {
      for (final worker in workers) {
        worker.dispose();
      }
    }
  }

  /// 逐页拉取云端直到覆盖可见范围，再刷新来源角标；只用于默认的时间倒序
  void _confirmSources(List<HistoryItemModel> items) {
    final until = items.lastOrNull?.viewAt;
    if (until == null ||
        localHistory.sessionState.cursor == null ||
        baseCtr.confirming) {
      return;
    }
    baseCtr.confirming = true;
    unawaited(() async {
      try {
        while (await localHistory.confirmNextPage(until: until)) {}
      } finally {
        baseCtr.confirming = false;
        baseCtr.badgeRevision.value++;
      }
    }());
  }

  @override
  void onClose() {
    _listWorker?.dispose();
    tabController?.dispose();
    super.onClose();
  }

  @override
  Future<void> onReload() {
    _syncOnRefresh = false;
    scrollController.jumpToTop();
    return super.onReload();
  }
}
