import 'dart:async';

import 'package:PiliPlus/http/user.dart';
import 'package:PiliPlus/pages/history/base_controller.dart';
import 'package:PiliPlus/services/local_history/local_history_repository.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:get/get.dart';

/// The repository bound to the app's storage and the history API.
final LocalHistoryRepository localHistory = LocalHistoryRepository(
  box: GStorage.localHistory,
  cache: GStorage.localCache,
  fetchPage: (cursor) => UserHttp.historyList(
    type: 'all',
    max: cursor?.max,
    viewAt: cursor?.viewAt,
    business: cursor?.business,
  ),
  deleteKids: UserHttp.delHistory,
  clearCloud: UserHttp.clearHistory,
);

int? _currentMid;

/// Keeps the local history on the account [Accounts.history] points to.
///
/// Call it at startup and after anything that can change that account (login,
/// logout, account switch, import). When the account differs from the one the
/// runtime state belongs to, the state is dropped and a sync starts for the new
/// account; an open history page reloads.
void refreshLocalHistoryAccount() {
  final mid = Accounts.history.mid;
  if (mid == _currentMid) return;
  _currentMid = mid;
  localHistory.resetRuntimeState();
  if (mid != 0) {
    unawaited(localHistory.startSync(accountMid: mid));
  }
  if (Get.isRegistered<HistoryBaseController>()) {
    Get.find<HistoryBaseController>().listRevision.value++;
  }
}
