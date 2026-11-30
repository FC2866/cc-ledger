import 'package:uuid/uuid.dart';

import '../../../../core/money.dart';

const _uuid = Uuid();

/// 项目状态。对应 DDL 的 CHECK(status IN ('active','archived'))。
enum ProjectStatus {
  active('active'),
  archived('archived');

  const ProjectStatus(this.value);

  final String value;

  static ProjectStatus fromValue(String value) {
    return ProjectStatus.values.firstWhere(
      (s) => s.value == value,
      orElse: () => throw ArgumentError('未知项目状态: $value'),
    );
  }
}

/// 回本口径。对应 DDL 的 CHECK(break_even_basis IN ('fixed','cumulative','mixed'))。
///
/// 三者的差别不是「算法不同」，而是**这个项目根本不该用同一种方式衡量**：
/// - [fixed]：投入是一次性砸下去的（押金、设备、首批进货）。
///   净收益追平投入 = 回本，进度条成立，卡上给百分比和「还差多少」。
/// - [cumulative]：投入每天持续发生（每天进货、每天出摊）。
///   「累计支出」在涨，拿净收益去比一个会涨的分母，进度条永远贴在 0。
///   这种项目该看的是「今天赚没赚」，所以不给进度条，给日维度指标。
/// - [mixed]：先砸一笔启动成本，之后每天还有小额持续投入。
///   两种口径都对一半：算进分母进度条失真，不算进去「已回本」会提前亮。
///   所以同样不给进度条，只给日维度指标 + 累计净额。
enum BreakEvenBasis {
  fixed('fixed'),
  cumulative('cumulative'),
  mixed('mixed');

  const BreakEvenBasis(this.value);

  final String value;

  /// 只有一次性投入才谈得上「回本进度」。
  bool get showsProgress => this == BreakEvenBasis.fixed;

  /// 卡片上那个短标签。
  String get label => switch (this) {
        BreakEvenBasis.fixed => '一次性投入',
        BreakEvenBasis.cumulative => '持续投入',
        BreakEvenBasis.mixed => '混合投入',
      };

  /// 选择器里的解释，说明「为什么这个口径没有进度条」。
  String get hint => switch (this) {
        BreakEvenBasis.fixed => '先投一笔，赚回这笔钱就算回本',
        BreakEvenBasis.cumulative => '每天进货出摊，看今天赚没赚，不算回本百分比',
        BreakEvenBasis.mixed => '先投一笔，之后每天还有小额投入，同样只看日维度',
      };

  /// 未知值回落 fixed 而不是抛错：
  /// 口径只是一条展示规则，读到脏数据时让项目还能打开，比整页报错有用。
  static BreakEvenBasis fromValue(String? value) {
    for (final BreakEvenBasis basis in BreakEvenBasis.values) {
      if (basis.value == value) return basis;
    }
    return BreakEvenBasis.fixed;
  }
}

/// 专项项目（副业/摆摊等需要单独核算回本周期的经营体）。对应 DDL 表 projects。
///
/// 金额双轨制同 AccountModel：所有 xxxCents 存分，对应的 double getter 是元。
///
/// 三个阶段目标（指令 22）：
/// - [initialInvestmentCents] 投入：先花了多少。回本 = 净收益追平投入。
/// - [budgetCents] 预算：本轮最多还能花多少（支出口径，不是净额）。
/// - [profitTargetCents] 利润目标：回本之后还想再赚多少（净收益口径）。
class ProjectModel {
  const ProjectModel({
    required this.id,
    required this.name,
    required this.initialInvestmentCents,
    this.budgetCents = 0,
    this.profitTargetCents = 0,
    this.status = ProjectStatus.active,
    this.includeInGlobal = false,
    this.breakEvenBasis = BreakEvenBasis.fixed,
    required this.createdAt,
  });

  final String id;
  final String name;

  /// 初始投入，单位：分。
  final int initialInvestmentCents;

  /// 阶段投入预算上限，单位：分。0 表示不设预算。
  ///
  /// 口径是**支出**（进货、摊位费、运输……），不是净额：
  /// 预算管的是「这轮最多花多少」，收入进来不该解锁更多花钱额度。
  final int budgetCents;

  /// 利润目标，单位：分。0 表示不设目标。
  ///
  /// 口径是**净收益**（收入 − 支出），与回本节点同一条轴：
  /// 回本看 N >= 投入，利润目标看 N >= 目标。
  final int profitTargetCents;
  final ProjectStatus status;

  /// 该项目的收支是否计入全盘（模式 B）汇总。
  final bool includeInGlobal;

  /// 回本口径。决定卡片上是给「回本进度条」还是给「今天赚没赚」。
  ///
  /// 这是**项目的经营形态**，不是用户的偏好设置：摆摊每天进货的项目
  /// 换成 fixed 也变不出有意义的进度条，所以它跟着项目走、可随时改。
  final BreakEvenBasis breakEvenBasis;
  final int createdAt;

  /// 初始投入，单位：元。展示用。
  double get initialInvestment => Money.toYuan(initialInvestmentCents);

  String get initialInvestmentText => Money.formatCents(initialInvestmentCents);

  /// 预算上限，单位：元。
  double get budget => Money.toYuan(budgetCents);

  String get budgetText => Money.formatCents(budgetCents);

  bool get hasBudget => budgetCents > 0;

  double get profitTarget => Money.toYuan(profitTargetCents);

  String get profitTargetText => Money.formatCents(profitTargetCents);

  bool get hasProfitTarget => profitTargetCents > 0;

  bool get isActive => status == ProjectStatus.active;

  factory ProjectModel.create({
    required String name,
    double initialInvestment = 0,
    double budget = 0,
    double profitTarget = 0,
    ProjectStatus status = ProjectStatus.active,
    bool includeInGlobal = false,
    BreakEvenBasis breakEvenBasis = BreakEvenBasis.fixed,
    String? id,
    int? nowMs,
  }) {
    return ProjectModel(
      id: id ?? _uuid.v4(),
      name: name,
      initialInvestmentCents: Money.fromYuan(initialInvestment),
      budgetCents: Money.fromYuan(budget),
      profitTargetCents: Money.fromYuan(profitTarget),
      status: status,
      includeInGlobal: includeInGlobal,
      breakEvenBasis: breakEvenBasis,
      createdAt: nowMs ?? DateTime.now().millisecondsSinceEpoch,
    );
  }

  factory ProjectModel.fromMap(Map<String, Object?> map) {
    return ProjectModel(
      id: map['id']! as String,
      name: map['name']! as String,
      initialInvestmentCents: (map['initial_investment'] as num?)?.toInt() ?? 0,
      budgetCents: (map['budget_cents'] as num?)?.toInt() ?? 0,
      profitTargetCents: (map['profit_target_cents'] as num?)?.toInt() ?? 0,
      status: ProjectStatus.fromValue((map['status'] as String?) ?? 'active'),
      includeInGlobal: ((map['include_in_global'] as num?)?.toInt() ?? 0) == 1,
      breakEvenBasis: BreakEvenBasis.fromValue(
        map['break_even_basis'] as String?,
      ),
      createdAt: (map['created_at'] as num).toInt(),
    );
  }

  Map<String, Object?> toMap() {
    return <String, Object?>{
      'id': id,
      'name': name,
      'initial_investment': initialInvestmentCents,
      'budget_cents': budgetCents,
      'profit_target_cents': profitTargetCents,
      'status': status.value,
      'include_in_global': includeInGlobal ? 1 : 0,
      'break_even_basis': breakEvenBasis.value,
      'created_at': createdAt,
    };
  }

  ProjectModel copyWith({
    String? name,
    int? initialInvestmentCents,
    int? budgetCents,
    int? profitTargetCents,
    ProjectStatus? status,
    bool? includeInGlobal,
    BreakEvenBasis? breakEvenBasis,
  }) {
    return ProjectModel(
      id: id,
      name: name ?? this.name,
      initialInvestmentCents:
          initialInvestmentCents ?? this.initialInvestmentCents,
      budgetCents: budgetCents ?? this.budgetCents,
      profitTargetCents: profitTargetCents ?? this.profitTargetCents,
      status: status ?? this.status,
      includeInGlobal: includeInGlobal ?? this.includeInGlobal,
      breakEvenBasis: breakEvenBasis ?? this.breakEvenBasis,
      createdAt: createdAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is ProjectModel && other.id == id);

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() =>
      'ProjectModel(id: $id, name: $name, investment: $initialInvestmentText, '
      'budget: $budgetText, profitTarget: $profitTargetText, '
      'basis: ${breakEvenBasis.value}, status: ${status.value})';
}
