import 'package:PiliPlus/common/widgets/dialog/dialog.dart';
import 'package:PiliPlus/http/user.dart';
import 'package:PiliPlus/services/local_history/local_history.dart';
import 'package:PiliPlus/services/local_history/local_history_repository.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class HistoryBaseController extends GetxController {
  RxBool pauseStatus = false.obs;

  RxBool enableMultiSelect = false.obs;
  RxInt checkedCount = 0.obs;

  Account get account => Accounts.history;

  // 各 tab 共用的排序与日期筛选
  final sortOrder = HistorySortOrder.viewAtDesc.obs;
  final dateFilter = Rx<DateTimeRange?>(null);

  /// 所有 tab 需要重读本地记录时递增
  final listRevision = 0.obs;

  /// 云端/本地来源角标可能变化时递增
  final badgeRevision = 0.obs;

  /// 有 tab 正在逐页确认来源角标
  bool confirming = false;

  bool get isDefaultQuery =>
      sortOrder.value == HistorySortOrder.viewAtDesc &&
      dateFilter.value == null;

  int? get filterFrom {
    final range = dateFilter.value;
    if (range == null) return null;
    final start = range.start;
    return DateTime(
          start.year,
          start.month,
          start.day,
        ).millisecondsSinceEpoch ~/
        Duration.millisecondsPerSecond;
  }

  int? get filterTo {
    final range = dateFilter.value;
    if (range == null) return null;
    final end = range.end;
    return DateTime(
          end.year,
          end.month,
          end.day,
          23,
          59,
          59,
        ).millisecondsSinceEpoch ~/
        Duration.millisecondsPerSecond;
  }

  void resetQuery() {
    sortOrder.value = HistorySortOrder.viewAtDesc;
    dateFilter.value = null;
    listRevision.value++;
  }

  /// 用户不愿中断正在进行的同步时返回 false
  Future<bool> applyQuery(
    BuildContext context, {
    HistorySortOrder? sort,
    DateTimeRange? date,
    bool clearDate = false,
  }) async {
    final targetSort = sort ?? sortOrder.value;
    final targetDate = clearDate ? null : (date ?? dateFilter.value);
    if (targetSort == sortOrder.value && targetDate == dateFilter.value) {
      return true;
    }

    // 同步未完成时筛选结果会不完整
    final targetIsDefault =
        targetSort == HistorySortOrder.viewAtDesc && targetDate == null;
    if (!targetIsDefault && localHistory.sessionState.isSyncing.value) {
      final confirmed = await showConfirmDialog(
        context: context,
        title: const Text('终止云端同步？'),
        content: const Text(
          '云端历史记录正在同步中，使用排序或日期筛选会终止同步。\n已同步到本地的记录会保留，下次进入页面将重新同步。',
        ),
      );
      if (!confirmed) return false;
      localHistory.cancelActiveSync();
    }

    sortOrder.value = targetSort;
    dateFilter.value = targetDate;
    listRevision.value++;
    return true;
  }

  // 清空观看历史
  void onClearHistory(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空观看历史'),
        content: const Text('选择清空范围'),
        actions: [
          TextButton(
            onPressed: Get.back,
            child: Text(
              '取消',
              style: TextStyle(color: Theme.of(context).colorScheme.outline),
            ),
          ),
          TextButton(
            onPressed: () => _clearHistory(HistoryClearMode.cloudOnly),
            child: const Text('仅云端'),
          ),
          TextButton(
            onPressed: () => _clearHistory(HistoryClearMode.both),
            child: Text(
              '云端和本地',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _clearHistory(HistoryClearMode mode) async {
    Get.back();
    SmartDialog.showLoading(msg: '请求中');
    final res = await localHistory.clearHistory(
      accountMid: account.mid,
      mode: mode,
    );
    SmartDialog.dismiss();
    if (res.isSuccess) {
      if (mode == HistoryClearMode.both) {
        SmartDialog.showToast('已清空全部记录');
        listRevision.value++;
      } else {
        SmartDialog.showToast('已清空云端记录');
        badgeRevision.value++;
      }
    } else {
      res.toast();
    }
  }

  // 暂停观看历史
  void onPauseHistory(BuildContext context) {
    final pauseStatus = !this.pauseStatus.value;
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('提示'),
        content: Text(pauseStatus ? '啊叻？你要暂停历史记录功能吗？' : '啊叻？要恢复历史记录功能吗？'),
        actions: [
          TextButton(
            onPressed: Get.back,
            child: Text(
              '取消',
              style: TextStyle(color: Theme.of(context).colorScheme.outline),
            ),
          ),
          TextButton(
            onPressed: () async {
              SmartDialog.showLoading(msg: '请求中');
              final res = await UserHttp.pauseHistory(
                pauseStatus,
                account: account,
              );
              SmartDialog.dismiss();
              if (res.isSuccess) {
                SmartDialog.showToast(pauseStatus ? '暂停观看历史' : '恢复观看历史');
                this.pauseStatus.value = pauseStatus;
                GStorage.localCache.put(
                  LocalCacheKey.historyPause,
                  pauseStatus,
                );
              } else {
                res.toast();
              }
              Get.back();
            },
            child: Text(pauseStatus ? '确认暂停' : '确认恢复'),
          ),
        ],
      ),
    );
  }
}
