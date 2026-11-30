import '../../transactions/data/models/transaction_model.dart';
import '../data/models/project_model.dart';

/// 单个专项项目的盈亏指标。金额全部是「分」，比率是 double。
///
/// 字段命名对齐主文档 4.2 的符号：I=累计收入、E=累计支出、N=净收益、
/// B=距离回本还差多少。
///
/// 指令 22 加了两个阶段目标（都可选，0 表示未设置）：
/// - 预算 [budgetCents]：支出口径的「最多还能花多少」。
/// - 利润目标 [profitTargetCents]：净收益口径的「回本之后还想再赚多少」。
/// 项目某一天的收支（日维度看板的最小单元）。
///
/// [dayStartMs] 是本地日 00:00 的毫秒戳，和流水分组的 [TransactionDayGroup]
/// 用同一套键，这样「项目日看板」和「流水按天分组」不会出现半天错位。
class ProjectDailyPoint {
  const ProjectDailyPoint({
    required this.dayStartMs,
    required this.incomeCents,
    required this.expenseCents,
  });

  final int dayStartMs;
  final int incomeCents;
  final int expenseCents;

  int get netCents => incomeCents - expenseCents;

  bool get isEmpty => incomeCents == 0 && expenseCents == 0;

  DateTime get date => DateTime.fromMillisecondsSinceEpoch(dayStartMs);

  /// 图上的轴标签：`11/29`。
  String get label {
    final DateTime d = date;
    return '${d.month}/${d.day}';
  }

  @override
  String toString() =>
      'ProjectDailyPoint($label, in: $incomeCents, out: $expenseCents)';
}

class ProjectMetrics {
  const ProjectMetrics({
    required this.projectId,
    required this.incomeCents,
    required this.expenseCents,
    required this.initialInvestmentCents,
    this.budgetCents = 0,
    this.profitTargetCents = 0,
    this.breakEvenBasis = BreakEvenBasis.fixed,
    this.dailyPoints = const <ProjectDailyPoint>[],
    this.todayStartMs = 0,
  });

  final String projectId;

  /// I：累计收入。
  final int incomeCents;

  /// E：累计支出。
  final int expenseCents;

  /// 初始投入。
  final int initialInvestmentCents;

  /// 阶段投入预算上限，0 = 不设。
  final int budgetCents;

  /// 利润目标，0 = 不设。
  final int profitTargetCents;

  /// 回本口径。见 [BreakEvenBasis]。
  final BreakEvenBasis breakEvenBasis;

  /// 最近若干天的日维度序列（升序，末尾是今天）。只在非 fixed 口径下画图。
  final List<ProjectDailyPoint> dailyPoints;

  /// 今天的 00:00（本地）。0 表示调用方没传时钟，日维度指标全部为 0。
  final int todayStartMs;

  /// 只有一次性投入的项目才谈得上「回本进度」。
  ///
  /// cumulative / mixed 口径下 [progress] 与 [roi] 仍在算，但 UI 不展示：
  /// 持续投入的项目里，「累计支出」本身在涨，分母跟着涨，
  /// 进度条只会永远贴在 0 附近，看起来像「这个项目一直没进展」。
  bool get showsProgress => breakEvenBasis.showsProgress;

  /// 今天这一天（按 [todayStartMs] 判定）。
  ProjectDailyPoint? get today {
    if (todayStartMs <= 0) return null;
    for (final ProjectDailyPoint point in dailyPoints) {
      if (point.dayStartMs == todayStartMs) return point;
    }
    return null;
  }

  /// 今日投入（支出）。没有今天的数据时为 0。
  int get todayExpenseCents => today?.expenseCents ?? 0;

  /// 今日收入。
  int get todayIncomeCents => today?.incomeCents ?? 0;

  /// 今日净额 = 今日收入 - 今日投入。
  int get todayNetCents => today?.netCents ?? 0;

  /// 有收支记录的天数（用来判断「日看板够不够画」）。
  int get activeDayCount =>
      dailyPoints.where((ProjectDailyPoint p) => !p.isEmpty).length;

  /// N = I - E。可为负（还没卖出去就先花了钱）。
  int get netCents => incomeCents - expenseCents;

  /// B = 初始投入 - N。正数表示还差多少回本，负数表示已超出的部分。
  int get breakEvenGapCents => initialInvestmentCents - netCents;

  /// 距离回本还差的金额，永不为负（已回本时为 0）。
  int get remainingToBreakEvenCents =>
      breakEvenGapCents > 0 ? breakEvenGapCents : 0;

  /// 已回本时超出初始投入的金额，未回本时为 0。
  int get surplusCents => breakEvenGapCents < 0 ? -breakEvenGapCents : 0;

  /// 是否已回本：净收益 >= 初始投入。
  ///
  /// 注意这个判定对三种口径都成立 —— 它只是「累计净收益有没有追平那条线」。
  /// 变的是**要不要把它显示成进度条**（见 [showsProgress]），不是算法。
  bool get isBreakEven => netCents >= initialInvestmentCents;

  /// 回本进度，0.0 ~ 1.0。
  ///
  /// - 初始投入为 0（无投入的纯收入项目）：净收益非负即视为 100%，否则 0%。
  /// - 净收益为负：进度 0%，不回退成负数（进度条不显示负值）。
  double get progress {
    if (initialInvestmentCents <= 0) {
      return netCents >= 0 ? 1.0 : 0.0;
    }
    final ratio = netCents / initialInvestmentCents;
    if (ratio.isNaN) return 0.0;
    return ratio.clamp(0.0, 1.0).toDouble();
  }

  /// 投资回报率，仅在已回本时有意义：(N - 初始投入) / 初始投入。
  ///
  /// 未回本时返回 0.0 —— 此时谈「回报率」是负数百分比，UI 上更容易被误读成
  /// 「亏了 x%」，而真实语义是「还没回本，看进度条」。亏损看 [netCents]。
  /// 初始投入为 0 时同样返回 0.0，避免除零得到 Infinity。
  double get roi {
    if (!isBreakEven || initialInvestmentCents <= 0) return 0.0;
    return (netCents - initialInvestmentCents) / initialInvestmentCents;
  }

  /// 未回本时也有意义的原始回报率：(N - 初始投入) / 初始投入。
  /// 初始投入为 0 时返回 null（无定义）。
  double? get rawRoi {
    if (initialInvestmentCents <= 0) return null;
    return (netCents - initialInvestmentCents) / initialInvestmentCents;
  }

  // ── 预算（支出口径） ────────────────────────────────────────────

  bool get hasBudget => budgetCents > 0;

  /// 预算还剩多少，可为负（超支）。未设预算时为 0。
  int get budgetRemainingCents => hasBudget ? budgetCents - expenseCents : 0;

  /// 预算用掉的比例，0.0 ~ 1.0 封顶。未设预算时为 0。
  ///
  /// 封顶在 1.0 而不是允许超过：进度条画到 120% 会溢出容器，
  /// 超支的事实由 [isOverBudget] 和文案表达，不靠条长表达。
  double get budgetUsage {
    if (!hasBudget) return 0.0;
    if (expenseCents <= 0) return 0.0;
    return (expenseCents / budgetCents).clamp(0.0, 1.0).toDouble();
  }

  /// 是否已超预算。
  bool get isOverBudget => hasBudget && expenseCents > budgetCents;

  /// 是否接近预算上限（>= 80% 且未超）。
  bool get isNearBudget =>
      hasBudget && !isOverBudget && expenseCents * 100 >= budgetCents * 80;

  // ── 利润目标（净收益口径） ──────────────────────────────────────

  bool get hasProfitTarget => profitTargetCents > 0;

  /// 距离利润目标还差的净收益，已达成时为 0。
  int get remainingToProfitTargetCents {
    if (!hasProfitTarget) return 0;
    final int gap = profitTargetCents - netCents;
    return gap > 0 ? gap : 0;
  }

  /// 是否达成利润目标。
  bool get isProfitReached => hasProfitTarget && netCents >= profitTargetCents;

  /// 利润目标进度，0.0 ~ 1.0。未设目标时为 0。
  ///
  /// 目标可能为负（亏着也要有个止损线）时按「已达到」处理：
  /// 净收益只要不比目标更差就算达标。
  double get profitProgress {
    if (!hasProfitTarget) return 0.0;
    if (netCents <= 0) return 0.0;
    final double ratio = netCents / profitTargetCents;
    if (ratio.isNaN) return 0.0;
    return ratio.clamp(0.0, 1.0).toDouble();
  }

  @override
  String toString() => 'ProjectMetrics(project: $projectId, I: $incomeCents, '
      'E: $expenseCents, N: $netCents, breakEven: $isBreakEven, '
      'progress: ${progress.toStringAsFixed(2)}, '
      'budget: $expenseCents/$budgetCents, '
      'profitTarget: $profitTargetCents)';
}

/// 项目盈亏计算器。
///
/// **纯 Dart**：不 import sqflite、不碰数据库、不读时钟。输入是已经取好的
/// 项目与交易列表，输出是不可变的指标对象。这样它能在单元测试里被穷举边界，
/// 也能在 UI 层做「改一个数字立刻预览」的即时计算。
class ProjectCalculator {
  const ProjectCalculator();

  /// 日维度看板回看的天数（含今天）。
  static const int dailyWindow = 14;

  /// 计算单个项目的盈亏指标。
  ///
  /// [transactions] 应是该项目的全部流水；传进来别的项目的流水不会被过滤——
  /// 调用方用 TransactionDao.getByProject 保证输入正确，这里只做纯计算，
  /// 不猜测、不静默纠错（静默过滤会掩盖上游查询 bug）。
  ProjectMetrics calculate({
    required ProjectModel project,
    required List<TransactionModel> transactions,
    int? nowMs,
  }) {
    var income = 0;
    var expense = 0;
    for (final transaction in transactions) {
      switch (transaction.type) {
        case TransactionType.income:
          income += transaction.amountCents;
        case TransactionType.expense:
          expense += transaction.amountCents;
        case TransactionType.transfer:
          // 转账只是账户间搬钱，不是经营收支。
          break;
      }
    }
    final List<ProjectDailyPoint> daily = _buildDailyPoints(
      transactions: transactions,
      nowMs: nowMs,
    );
    return ProjectMetrics(
      projectId: project.id,
      incomeCents: income,
      expenseCents: expense,
      initialInvestmentCents: project.initialInvestmentCents,
      budgetCents: project.budgetCents,
      profitTargetCents: project.profitTargetCents,
      breakEvenBasis: project.breakEvenBasis,
      dailyPoints: daily,
      todayStartMs: daily.isEmpty ? 0 : daily.last.dayStartMs,
    );
  }

  /// 把流水摊成「最近 [dailyWindow] 天」的连续日序列，末尾是今天。
  ///
  /// 【为什么补零天而不是只给有记录的天】
  /// 双柱图靠**等宽的时间槽**表达节奏：只画有记录的天，
  /// 「11/20 记了 30 元、11/27 记了 30 元」会被画成两根相邻的柱子，
  /// 看上去像连着两天都在投。补上中间的空天，间距才是真的。
  ///
  /// 窗口取 14 天：再长柱宽就细到看不清，再短又看不出「每天在投」这件事。
  List<ProjectDailyPoint> _buildDailyPoints({
    required List<TransactionModel> transactions,
    required int? nowMs,
  }) {
    final int stamp = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final int todayStart = _dayStartOf(stamp);

    // 每天两个槽：[0] 收入、[1] 支出。转账在上一行的 continue 里已经剔掉，
    // 所以这里只剩 income / expense 两种类型，不需要再判 transfer。
    final Map<int, List<int>> buckets = <int, List<int>>{};
    for (final TransactionModel transaction in transactions) {
      if (transaction.isTransfer) continue;
      final int dayStart = _dayStartOf(transaction.date);
      final List<int> bucket = buckets.putIfAbsent(dayStart, () => <int>[0, 0]);
      if (transaction.type == TransactionType.income) {
        bucket[0] += transaction.amountCents;
      } else {
        bucket[1] += transaction.amountCents;
      }
    }

    final List<ProjectDailyPoint> out = <ProjectDailyPoint>[];
    for (int i = dailyWindow - 1; i >= 0; i--) {
      final int dayStart = _shiftDays(todayStart, -i);
      final List<int>? bucket = buckets[dayStart];
      out.add(
        ProjectDailyPoint(
          dayStartMs: dayStart,
          incomeCents: bucket?[0] ?? 0,
          expenseCents: bucket?[1] ?? 0,
        ),
      );
    }
    return List<ProjectDailyPoint>.unmodifiable(out);
  }

  /// 本地日 00:00 的毫秒戳。
  static int _dayStartOf(int ms) {
    final DateTime dt = DateTime.fromMillisecondsSinceEpoch(ms);
    return DateTime(dt.year, dt.month, dt.day).millisecondsSinceEpoch;
  }

  /// 按自然日平移（用 DateTime 的日历运算而不是 `ms - days*86400000`：
  /// 后者遇到夏令时那天会偏一小时，落进前一天）。
  static int _shiftDays(int dayStartMs, int deltaDays) {
    final DateTime dt = DateTime.fromMillisecondsSinceEpoch(dayStartMs);
    return DateTime(dt.year, dt.month, dt.day + deltaDays)
        .millisecondsSinceEpoch;
  }

  /// 批量计算（项目列表页用，避免每行 new 一次计算器）。
  Map<String, ProjectMetrics> calculateAll({
    required List<ProjectModel> projects,
    required List<TransactionModel> transactions,
    int? nowMs,
  }) {
    final grouped = <String, List<TransactionModel>>{};
    for (final transaction in transactions) {
      final projectId = transaction.projectId;
      if (projectId == null) continue;
      grouped
          .putIfAbsent(projectId, () => <TransactionModel>[])
          .add(transaction);
    }
    return <String, ProjectMetrics>{
      for (final project in projects)
        project.id: calculate(
          project: project,
          transactions: grouped[project.id] ?? const <TransactionModel>[],
          nowMs: nowMs,
        ),
    };
  }
}
