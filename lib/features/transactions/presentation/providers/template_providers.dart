import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../data/models/template_model.dart';

/// 快捷模板列表（指令 22 一①）。
///
/// 模板是纯配置数据，不参与余额，所以不需要 bump 账目版本号；
/// 每次写操作后 `invalidateSelf()` 重查即可。
class TemplateListNotifier extends AsyncNotifier<List<TemplateModel>> {
  @override
  Future<List<TemplateModel>> build() {
    return ref.watch(templateDaoProvider).getAll();
  }

  Future<void> addTemplate(TemplateModel template) async {
    await ref.read(templateDaoProvider).insert(template);
    ref.invalidateSelf();
  }

  Future<void> updateTemplate(TemplateModel template) async {
    await ref.read(templateDaoProvider).update(template);
    ref.invalidateSelf();
  }

  Future<void> deleteTemplate(String id) async {
    await ref.read(templateDaoProvider).delete(id);
    ref.invalidateSelf();
  }

  /// 用过一次：计数 +1 并刷新，让常用的模板浮到前面。
  Future<void> markUsed(String id) async {
    await ref.read(templateDaoProvider).incrementUseCount(id);
    ref.invalidateSelf();
  }
}

final templateListProvider =
    AsyncNotifierProvider<TemplateListNotifier, List<TemplateModel>>(
  TemplateListNotifier.new,
);
