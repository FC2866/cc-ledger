import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../features/transactions/data/models/transaction_model.dart';
import '../../data/sample_ledger.dart';

/// 示例账本当前有多少笔（V14 / P2-3）。
///
/// watch [ledgerRevisionProvider]：载入/移除都会 bump 版本号，设置页那行
/// 「已载入 33 笔」自动跟着变，不需要手动刷新。
final FutureProvider<int> sampleLedgerCountProvider = FutureProvider<int>((
  Ref ref,
) {
  ref.watch(ledgerRevisionProvider);
  return SampleLedger.count(database: ref.watch(databaseProvider));
});

/// 示例来源的常量转发，方便 UI 层不直接依赖模型文件。
const TransactionSource kSampleSource = TransactionSource.sample;
