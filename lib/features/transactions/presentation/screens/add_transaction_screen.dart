import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/assistant_defaults_provider.dart';
import '../../../../app/providers.dart';
import '../../../projects/data/models/project_model.dart';
import '../../../projects/presentation/providers/project_providers.dart';
import '../../../../core/money.dart';
import '../../../../core/utils/amount_input_controller.dart';
import '../../../../shared/utils/app_page_route.dart';
import '../../../../shared/utils/feedback_helper.dart';
import '../../../../shared/utils/motion.dart';
import '../../../../app/config/app_theme.dart';
import '../../../../shared/widgets/account_selector.dart';
import '../../../../shared/widgets/app_toast.dart';
import '../../../../shared/widgets/category_selector.dart';
import '../../../../shared/widgets/custom_keypad.dart';
import '../../../../shared/widgets/ledger_app_bar.dart';
import '../../../../shared/widgets/project_chip_selector.dart';
import '../../../../shared/widgets/quick_pick_bar.dart';
import '../../../../shared/widgets/success_ripple.dart';
import '../../data/models/account_model.dart';
import '../../data/models/category_model.dart';
import '../../data/models/template_model.dart';
import '../../data/models/transaction_model.dart';
import '../providers/account_providers.dart';
import '../providers/category_providers.dart';
import '../providers/template_providers.dart';
import '../providers/transaction_providers.dart';
import '../widgets/project_today_hint.dart';
import '../widgets/tag_field.dart';
import '../widgets/tag_picker_sheet.dart';
import '../widgets/template_save_dialog.dart';
import '../widgets/template_strip.dart';

/// 快速记账录入页。
///
/// 目标：**3 秒记一笔**。为此做了三个取舍：
///
/// 1. **不弹系统键盘**：金额走 [AmountDisplayBar] + [CustomKeypad]（自带表达式
///    求值），点击响应是纯 setState 级别，没有输入法往返延迟，也不会被候选栏
///    顶掉半屏。
/// 2. **所有选择器一屏铺开**：分类网格 + 账户横滑 + 项目标签，不做二级页面。
///    多一次跳转就多一秒。
/// 3. **保存即返回**：点底部「确定记账」→ 落库 → Toast → pop，不给用户
///    「确认一下」的机会，因为记账这个动作本身不需要二次确认
///    （记错了删掉比多一步便宜）。
///
/// 键盘是**浮层**而不是布局里的一员（指令 26）：展开时盖住内容区，内容位置
/// 一动不动；收起靠点遮罩、点金额条、或选完分类 / 账户 / 归属。
/// 落库动作只挂在底部那条常驻全宽按钮上，键盘主键只剩 "="。
///
/// 校验只在提交时做，输入过程中不打断 —— 打字中途弹红字是最劝退的交互。
class AddTransactionScreen extends ConsumerStatefulWidget {
  const AddTransactionScreen({
    super.key,
    this.initialType = TransactionType.expense,
    this.initialDate,
    this.initialTransaction,
    this.initialProjectId,
    this.initialAmountCents,
    this.initialCategoryId,
    this.initialAccountId,
    this.initialNote,
  });

  /// 初始收支类型。从收入列表点「+」进来时可以直接落位。
  final TransactionType initialType;

  /// 初始日期，默认今天。
  final DateTime? initialDate;

  /// 编辑模式：非空表示「改这一笔」而不是「新记一笔」。
  ///
  /// 传了它之后 [initialType] / [initialDate] 被忽略 —— 所有字段都从这笔
  /// 流水回填，避免调用方同时传两套互相矛盾的初始值。
  final TransactionModel? initialTransaction;

  /// 预填并**锁定**的项目 id（指令 10 的项目详情页用）。
  ///
  /// 与「读全局视角自动归属」的区别：那条路靠的是用户先在项目看板里点进项目、
  /// 全局视角已经切过去了；而项目详情页**不该**为了记一笔去改全局视角
  /// （退出后首页会串味），所以由调用方显式传进来，且锁住不让改 ——
  /// 用户是从「市集摆摊」页面点的记账，这笔账的归属没有第二种答案。
  final String? initialProjectId;

  /// 自动捕获带进来的金额（分）。
  ///
  /// 【为什么传分而不是字符串】金额在上游已经是解析好的 int 分，
  /// 让它转成 "28.50" 再转回来一次，等于多给浮点一次下手的机会。
  /// 这里只在建 [AmountInputController] 那一刻格式化成原文。
  final int? initialAmountCents;

  /// 自动捕获猜出来的分类 / 账户。猜不出来时为 null，交给默认值补。
  final String? initialCategoryId;
  final String? initialAccountId;

  /// 自动捕获剥出来的备注（原文减掉分类名、账户名、金额与动词）。
  final String? initialNote;

  /// 统一入口。返回 `true` 表示保存成功。
  static Future<bool?> push(
    BuildContext context, {
    TransactionType initialType = TransactionType.expense,
    DateTime? initialDate,
    TransactionModel? initialTransaction,
    String? initialProjectId,
    int? initialAmountCents,
    String? initialCategoryId,
    String? initialAccountId,
    String? initialNote,
  }) {
    return Navigator.of(context).push<bool>(
      AppPageRoute<bool>(
        builder: (BuildContext _) => AddTransactionScreen(
          initialType: initialType,
          initialDate: initialDate,
          initialTransaction: initialTransaction,
          initialProjectId: initialProjectId,
          initialAmountCents: initialAmountCents,
          initialCategoryId: initialCategoryId,
          initialAccountId: initialAccountId,
          initialNote: initialNote,
        ),
      ),
    );
  }

  @override
  ConsumerState<AddTransactionScreen> createState() =>
      _AddTransactionScreenState();
}

class _AddTransactionScreenState extends ConsumerState<AddTransactionScreen> {
  /// 编辑模式下由 initState 回填金额表达式，所以这里不能就地初始化。
  late final AmountInputController _amount;

  late TransactionType _type = widget.initialType;
  late DateTime _date = widget.initialDate ?? DateTime.now();

  String? _categoryId;
  String? _accountId;
  String? _targetAccountId;
  String? _projectId;

  String? _errorText;
  bool _saving = false;

  /// 「确定记账」那颗按钮的外框（V26 / V-7 光环起点）。
  ///
  /// 挂在 SizedBox 而不是 FilledButton 上：按钮自己已经带着测试要认的
  /// `add-tx-submit` key，一个 Widget 只能有一个 key。外框和按钮同尺寸，
  /// 取它的中心就是取按钮的中心。
  final GlobalKey _submitKey = GlobalKey();

  /// 备注输入。指令 21 之前备注只能编辑时保留、新建时永远是空 ——
  /// 记账页不填备注，事后翻流水就只能看金额猜这是哪一笔。
  final TextEditingController _note = TextEditingController();

  /// 这笔账挂的标签（V7 三）。
  ///
  /// 存成可变的 List 而不是 Set：标签是有顺序的（先挂的排前面），
  /// 而渲染那一排胶囊的顺序就是用户点选的顺序 —— 用 Set 会按哈希
  /// 排，第二次进来标签位置就变了。去重由 [_addTag] 自己保证。
  List<String> _tags = <String>[];

  /// 分类是否已展开全部（首屏只给两行）。
  bool _showAllCategories = false;

  /// 金额区折叠态：true 时只露一行金额条，键盘收起。
  ///
  /// 默认收起是刻意的：记账页打开的第一件事是「这多少钱」，
  /// 而不是先看一屏按键。16 个键在 320 短屏上要吃掉 368px，
  /// 展开后分类/账户/备注全被顶出可视区。收起后这些全在首屏，
  /// 点一下金额条再展开键盘，动作成本是一次点击。
  bool _padCollapsed = true;

  /// 内容区滚动控制器。
  ///
  /// 键盘展开后要主动把视图推到底：键盘盖住了下沿约 300px，
  /// 备注框本来在可视区里，现在落在键盘下面 —— 用户没做错任何事，
  /// 却要自己往上滑一次才能看见输入框。展开动作顺手补这一次滚动，
  /// 「点开键盘」和「看得见备注」就是同一件事。
  final ScrollController _scroll = ScrollController();

  /// 键盘浮层单键高度（与 [CustomKeypad] 的 rowHeight 一致）。
  static const double _kPadRowHeight = 56;

  /// 键盘浮层高度：4 行键 + 3 道缝 + 上下内边距。
  ///
  /// 给滚动区垫底部空白用。键盘是浮层、不参与 Column 布局，滚动区
  /// 并不知道它盖住了多少 —— 少了这段 padding，滚到底时最后一项
  /// （备注框）就永远停在键盘下面，够不着也看不见。
  ///
  /// 数值必须与 [CustomKeypad] 的实际排布同源：4 行 × rowHeight +
  /// 3 道 gap + padding 的上下各 12。改键盘行高时这里要一起改，
  /// 否则要么留白过多（滚出一块空），要么最后一格被吃掉几个像素。
  static const double _kPadHeight = _kPadRowHeight * 4 + 10 * 3 + 24;

  /// 键盘展开时内容区至少留出的高度：备注框 44 + 一点呼吸 12。
  /// [_padWindowHeight] 用它决定矮屏上键盘窗口要收多少。
  static const double _kContentBand = 56;

  /// 键盘窗口的下限（约两行 + 内边距）。再矮就没法按了，
  /// 宁可让备注这一屏看不见，也不能把键压成 20px。
  static const double _kPadMinWindow = 132;

  /// 备注框焦点。
  ///
  /// 由页面持有而不是交给 TextField 自动创建：点备注时要先收起自定义
  /// 键盘、再把焦点交过去，两件事得作用在同一个节点上，否则收起键盘
  /// 触发的重建会把刚点亮的焦点一起冲掉（用户看到的是「点备注没反应」）。
  final FocusNode _noteFocus = FocusNode();

  /// 编辑模式：当前是否在改一笔已存在的流水。
  bool get _isEditing => widget.initialTransaction != null;

  @override
  void initState() {
    super.initState();
    _initAmountAndScope();
    // 键盘每敲一下都回来看一眼：校验红字在用户重新输钱的那一刻就该消失，
    // 不能等到下次点提交才更新（那时候用户已经以为自己改好了）。
    _amount.addListener(_handleAmountChanged);
    _applyAssistantDefaults();
  }

  /// 金额表达式与项目归属的初值：编辑回填 > 入口指定 > 当前全局视角。
  ///
  /// 单独拆出来是为了让 [initState] 只有「建初值 + 挂监听」两件事 ——
  /// 三档优先级各自带 return，混在 initState 里会把挂监听那行挤到某个
  /// 分支后面去，出现「编辑模式下监听没挂上」这种只在一条路径上坏的 bug。
  void _initAmountAndScope() {
    final TransactionModel? editing = widget.initialTransaction;
    if (editing != null) {
      // 编辑优先：所有字段都从这笔流水回填，连视角默认值都不参与。
      _type = editing.type;
      _date = DateTime.fromMillisecondsSinceEpoch(editing.date);
      _categoryId = editing.categoryId;
      _accountId = editing.accountId;
      _targetAccountId = editing.targetAccountId;
      _projectId = editing.projectId;
      _note.text = editing.note ?? '';
      // 拷一份：TransactionModel.tags 是 unmodifiable，直接赋给可变的
      // _tags 会在第一次添加时抛 UnsupportedError。
      _tags = List<String>.of(editing.tags);
      _amount = AmountInputController(initial: editing.amountText);
      return;
    }

    // 【自动捕获预填】金额/分类/账户/备注都从草稿带进来。
    // 走 setExpression 而不是构造参数：AmountInputController 的
    // initial 要求是「表达式原文」，而这里拿到的是 int 分，必须先过
    // Money.formatCents 变成 "28.50"，否则会按 "2850" 显示成两千八。
    final int? cents = widget.initialAmountCents;
    _amount = AmountInputController(
      initial: cents == null
          ? AmountInputController.emptyExpression
          : Money.formatCents(cents),
    );
    _categoryId = widget.initialCategoryId;
    _accountId = widget.initialAccountId;
    final String? note = widget.initialNote;
    if (note != null && note.isNotEmpty) _note.text = note;
    // 优先级：调用方显式指定 > 当前全局视角。
    // 前者来自项目详情页（不改全局状态），后者来自看板里已经切过去的视角。
    if (widget.initialProjectId != null) {
      _projectId = widget.initialProjectId;
      return;
    }
    final LedgerScopeSelection selection = ref.read(activeLedgerScopeProvider);
    if (selection.isProjectMode) {
      _projectId = selection.effectiveProjectId;
    }
  }

  /// 把用户设过的「默认支付账户 / 默认分类」填进来。
  ///
  /// 【为什么不在 _initAmountAndScope 里同步填】偏好存在钥匙串里，读它是
  /// 异步的。initState 里没法 await，硬等会让记账页白屏一拍 —— 记账页
  /// 的第一帧必须立刻能按数字。
  ///
  /// 【为什么只在空位上填】用户手比这行代码快，先进来点了个分类，这时候
  /// 再把默认值盖上去就是把他的动作撤销了。已经选好的一律不动。
  ///
  /// 【为什么编辑模式整段跳过】改一笔老账时分类和账户都是那笔账自己的，
  /// 拿默认值去补会把用户原来记的东西改掉。
  Future<void> _applyAssistantDefaults() async {
    if (_isEditing) return;
    AssistantDefaults defaults;
    try {
      defaults = await ref.read(assistantDefaultsProvider.future);
    } catch (_) {
      return;
    }
    if (!mounted) return;
    final String? accountId = defaults.accountId;
    if (accountId != null) _fillDefaultAccount(accountId);
    if (_type != TransactionType.transfer) {
      _fillDefaultCategory(defaults.categoryIdFor(
        isExpense: _type == TransactionType.expense,
      ));
    }
  }

  /// 默认账户：id 必须还在、还必须启用。偏好与账户表之间没有外键，
  /// 用户删了账户之后钥匙串里那条就是孤儿，直接填进去会在提交时炸。
  void _fillDefaultAccount(String id) {
    if (_accountId != null) return;
    final List<AccountModel> accounts =
        ref.read(accountListNotifierProvider).valueOrNull ??
            const <AccountModel>[];
    for (final AccountModel a in accounts) {
      if (a.id == id && a.isActive) {
        setState(() => _accountId = a.id);
        return;
      }
    }
  }

  void _fillDefaultCategory(String? id) {
    if (_categoryId != null || id == null) return;
    final CategoryType wanted = _type == TransactionType.income
        ? CategoryType.income
        : CategoryType.expense;
    final List<CategoryModel> categories =
        ref.read(categoriesOfTypeProvider(wanted)).valueOrNull ??
            const <CategoryModel>[];
    for (final CategoryModel c in categories) {
      if (c.id == id) {
        setState(() => _categoryId = c.id);
        return;
      }
    }
  }

  @override
  void dispose() {
    _amount.removeListener(_handleAmountChanged);
    _amount.dispose();
    _noteFocus.dispose();
    _scroll.dispose();
    _note.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------ 交互

  void _changeType(TransactionType type) {
    if (type == _type) return;
    setState(() {
      _type = type;
      // 分类按收支分档，切档后旧 id 一定不属于新档，必须清掉。
      _categoryId = null;
      // 转入账户只在转账语义下成立。
      _targetAccountId = null;
      // 转账不属于任何项目的经营：项目统计本来就会跳过转账，留着归属
      // 只会让这笔钱在流水里挂着项目名、在项目视图里又查不到 —— 两边都错。
      if (type == TransactionType.transfer) _projectId = null;
      _errorText = null;
    });
    // 切到收入 / 支出时，把这一档的默认分类补上：用户设过一次，
    // 就不该每换一次档都逼他再点一遍。
    if (!_isEditing && type != TransactionType.transfer) {
      final AssistantDefaults defaults =
          ref.read(assistantDefaultsProvider).valueOrNull ??
              const AssistantDefaults();
      _fillDefaultCategory(defaults.categoryIdFor(
        isExpense: type == TransactionType.expense,
      ));
    }
  }

  /// 直接挂在 [AmountInputController] 上（ChangeNotifier），所以不带参数。
  void _handleAmountChanged() {
    if (_errorText == null) return;
    final int? cents = _amount.cents;
    if (cents != null && cents > 0) {
      setState(() => _errorText = null);
    }
  }

  /// 展开 / 收起金额键盘。
  ///
  /// 展开前先 unfocus：备注框正在输入时系统键盘是开着的，
  /// 两套键盘叠在一起，剩余高度会被吃到负数。
  void _togglePad() {
    if (_padCollapsed) {
      FocusScope.of(context).unfocus();
      setState(() => _padCollapsed = false);
      _revealNoteAfterPad();
    } else {
      setState(() => _padCollapsed = true);
    }
  }

  /// 收起键盘。点了分类 / 账户 / 归属时调：
  /// 选完东西下一步多半是继续选，键盘占着 270px 只会挡路。
  void _collapsePad() {
    if (!_padCollapsed) setState(() => _padCollapsed = true);
  }

  /// 第一级提交：确认金额（V12 批 0）。
  ///
  /// 三件事，顺序不能换：先把悬空的算式算完（12+5.5 → 17.5），
  /// 再收键盘，最后把内容区拉回顶部。
  ///
  /// 【为什么不顺手落库】用户此刻只是「钱输完了」，分类 / 账户 / 备注
  /// 大多还空着。这时候写库必然被 _validate 拦下（「请选择分类」），
  /// 于是键盘又弹回来 —— 一级提交变成了一次无效往返。
  ///
  /// 【为什么滚回顶部】收起键盘后内容区会从「被键盘顶上去的位置」
  /// 回落到原位，如果停在底部，用户看到的是备注和标签，而下一步要点的
  /// 分类在顶上。滚回顶部等于替他把视线也搬回去。
  void _confirmAmount() {
    if (_saving) return;
    if (_amount.hasOperator && _amount.canFold) {
      _amount.fold();
    }
    if (_errorText != null) {
      setState(() => _errorText = null);
    }
    _collapsePad();
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      0,
      duration: AppTheme.motionBase,
      curve: AppTheme.motionCurve,
    );
  }

  /// 键盘窗口高度。
  ///
  /// 正常屏上就是键盘整高（[_kPadHeight]）；矮屏上按「内容区高度 −
  /// [_kContentBand]」收敛，保证滚到底时备注还完整落在键盘上沿之上。
  /// 收敛到 [_kPadMinWindow] 就不再压了 —— 键太小按不准，那种屏
  /// （320×480，内容区 197px）只能靠收起键盘来填备注。
  static double _padWindowHeight(double viewportHeight) {
    final double room = viewportHeight - _kContentBand;
    if (room >= _kPadHeight) return _kPadHeight;
    if (room <= _kPadMinWindow) return _kPadMinWindow;
    return room;
  }

  /// 键盘展开后把视图推到底。
  ///
  /// 只做「滚到底」而不做「精确滚到备注」：备注本来就是内容区最后一项，
  /// 两者等价，而滚到底不依赖任何测量 —— 键盘高度、SafeArea、模板条
  /// 有没有出现都不会算错。
  ///
  /// 必须在下一帧做：这一帧滚动区的 maxScrollExtent 还是键盘展开前的
  /// 值（底部 padding 由 _padCollapsed 决定），当场滚会滚不到底。
  void _revealNoteAfterPad() {
    WidgetsBinding.instance.addPostFrameCallback((Duration _) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: AppTheme.motionBase,
        curve: AppTheme.motionCurve,
      );
    });
  }

  /// 点备注框：收起自定义键盘，并且**这一次点击就把焦点交过去**。
  ///
  /// 【为什么要手动 requestFocus】
  /// 收起键盘是一次 setState 重建。TextField 的 onTap 在重建之前触发，
  /// 它自己那次聚焦会被紧随其后的重建冲掉 —— 用户点了一下备注，键盘收了、
  /// 光标没来，得再点一次。收起（同步）+ 下一帧补焦点，两件事都做完，
  /// 才是「一次点击进入输入」。
  ///
  /// 系统键盘由 TextField 自己拉起，这里只管焦点与自定义键盘的互斥。
  void _handleNoteTap() {
    _collapsePad();
    if (_noteFocus.hasFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((Duration _) {
      if (mounted) _noteFocus.requestFocus();
    });
  }

  /// 打开标签弹层，选中后追加到 [_tags]。
  ///
  /// 打开前先收起自定义键盘：弹层用的是系统键盘，两套键盘同时在场
  /// 会把弹层顶到屏幕外面去。收起之后 [_padCollapsed] 已经是 true，
  /// 关掉弹层不会让用户面对一屏按键。
  Future<void> _openTagPicker() async {
    _collapsePad();
    FocusScope.of(context).unfocus();
    final String? tag = await TagPickerSheet.show(
      context,
      selected: _tags.toSet(),
    );
    if (tag == null || !mounted) return;
    _addTag(tag);
  }

  /// 追加一个标签。重复的不加、空的忽略。
  ///
  /// 比较用 toLowerCase：用户可能先写「进货」再写「进货 」，trim 之后
  /// 相等就挡掉；大小写不做合并 —— 「VIP」和「vip」在中文记账里是两个
  /// 词的概率很低，但强行合并会改掉用户写下的东西。
  void _addTag(String raw) {
    final String tag = raw.trim();
    if (tag.isEmpty) return;
    if (_tags.any((String t) => t.toLowerCase() == tag.toLowerCase())) return;
    setState(() {
      _tags = <String>[..._tags, tag];
    });
  }

  void _removeTag(String tag) {
    setState(() {
      _tags = _tags.where((String t) => t != tag).toList();
    });
  }

  /// 主键以「=」形态被按下：表达式已折叠成结果，顺手清掉残留的错误提示。
  void _handleFold() {
    if (_errorText != null) setState(() => _errorText = null);
  }

  /// 套用快捷模板（指令 22 一①）。
  ///
  /// 金额为 0 的模板**不碰**金额输入框：摆摊每天金额不同，
  /// 预填一个数字反而要用户先删一遍。其余字段一律覆盖 ——
  /// 模板的意义就是「这些全替我想好了」，留一半不填反而更费事。
  ///
  /// 锁定的项目归属（从项目详情页进来）不被模板改写：
  /// 那笔账的归属由入口决定，模板不该有这个权力。
  void _applyTemplate(TemplateModel template) {
    setState(() {
      _type = template.type;
      _categoryId = template.categoryId;
      _accountId = template.accountId;
      _targetAccountId = template.targetAccountId;
      if (widget.initialProjectId == null) {
        _projectId = template.projectId;
      }
      final String note = (template.note ?? '').trim();
      if (note.isNotEmpty) _note.text = note;
      _errorText = null;
      // 模板一次填完一整组字段，下一步是核对而不是继续输金额。
      // 和选分类 / 选账户 / 选项目一致：填完就收键盘，别挡着内容。
      _padCollapsed = true;
    });
    if (template.hasAmount) {
      _amount.setExpression(template.amountText);
    }
    ref.read(templateListProvider.notifier).markUsed(template.id);
    AppToast.success(context, '已套用「' + template.name + '」');
  }

  /// 把当前表单存成模板（指令 22 一①）。
  ///
  /// 存的是「现在的样子」，包括还没提交的金额表达式的结果。
  /// 金额留空（没填或填了 0）就存成 0，表示「只预填其余字段」。
  Future<void> _saveAsTemplate() async {
    final String? name = await TemplateSaveDialog.show(
      context,
      initialName: _note.text.trim().isEmpty ? null : _note.text.trim(),
    );
    if (name == null || !mounted) return;

    final int amountCents = _amount.cents ?? 0;
    final TemplateModel template = TemplateModel.create(
      name: name,
      type: _type,
      amount: amountCents / 100,
      categoryId: _categoryId,
      accountId: _accountId,
      targetAccountId: _targetAccountId,
      projectId: _projectId,
      note: _note.text.trim().isEmpty ? null : _note.text.trim(),
    ).copyWith(amountCents: amountCents);

    await ref.read(templateListProvider.notifier).addTemplate(template);
    if (!mounted) return;
    AppToast.success(context, '已存为模板「' + name + '」');
  }

  Future<void> _pickDate() async {
    final DateTime now = DateTime.now();
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 1, 12, 31),
    );
    if (picked == null || !mounted) return;
    setState(() => _date = picked);
  }

  /// 提交前校验。返回 null 表示通过。
  String? _validate(int? cents) {
    if (cents == null) {
      // 敲了 19 位以上时求值器会放弃（64 位 int 装不下），
      // 这时再说「请输入大于 0 的金额」就是撒谎 —— 用户明明敲了一大串。
      final String digits = _amount.expression.replaceAll(RegExp('[^0-9]'), '');
      return digits.length > 18 ? '金额超出可处理范围' : '请输入大于 0 的金额';
    }
    if (cents <= 0) return '请输入大于 0 的金额';
    if (_accountId == null) {
      return _type == TransactionType.transfer ? '请选择转出账户' : '请选择账户';
    }
    if (_type == TransactionType.transfer) {
      if (_targetAccountId == null) return '请选择转入账户';
      if (_targetAccountId == _accountId) return '转入账户不能与转出账户相同';
    } else if (_categoryId == null) {
      return '请选择分类';
    }
    return null;
  }

  Future<void> _save() async {
    if (_saving) return;

    // 【未求值的算式先算完】
    // 敲完 12+5.5 直接点「完成」，用户期望落库的是 17.5，
    // 而不是一句「还有运算符没算」。fold() 只在
    // hasOperator && isComplete && cents >= 0 时成立，
    // 12+ 这种悬空算式会落到下面的校验，走「展开键盘 + 明确提示」。
    if (_amount.hasOperator && _amount.canFold) {
      _amount.fold();
    }

    final int? cents = _amount.cents;
    final String? error = _validate(cents);
    if (error != null) {
      setState(() {
        _errorText = error;
        // 金额不合法时把键盘摊开：错误提示就贴在金额下面。
        // 收起态下一行红字孤零零挂着，用户不知道该按哪里改。
        _padCollapsed = false;
      });
      return;
    }

    final bool isTransfer = _type == TransactionType.transfer;
    // 统一走「以旧行为底、覆盖业务字段」的构造：
    // 新建时底是 createFromCents（新 id、createdAt = 现在），
    // 编辑时底是原流水（id / createdAt / note / sourceType 全部保留）。
    // 不直接用 copyWith —— 它无法把 categoryId 清成 null，而支出转转账时
    // 分类必须被清掉，否则会留下一笔带分类的转账。
    final TransactionModel base = widget.initialTransaction ??
        TransactionModel.createFromCents(
          amountCents: cents!,
          type: _type,
        );
    final TransactionModel draft = TransactionModel(
      id: base.id,
      amountCents: cents!,
      type: _type,
      categoryId: isTransfer ? null : _categoryId,
      accountId: _accountId,
      targetAccountId: isTransfer ? _targetAccountId : null,
      projectId: _projectId,
      date: _date.millisecondsSinceEpoch,
      // 新填的备注优先；没填就保留原来那笔的（编辑时不至于把旧备注抹掉）。
      note: _note.text.trim().isEmpty ? base.note : _note.text.trim(),
      sourceType: base.sourceType,
      rawInput: _amount.expression,
      tags: _tags,
      createdAt: base.createdAt,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );

    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      final TransactionListNotifier notifier =
          ref.read(transactionListNotifierProvider.notifier);
      if (_isEditing) {
        await notifier.updateTransaction(draft);
      } else {
        await notifier.addTransaction(draft);
      }
      if (!mounted) return;
      final NavigatorState navigator = Navigator.of(context);
      // 落库成功这一刻给一次轻震动：这是全 App 最高频的「我做好了」反馈，
      // 手指刚从「完成」键上抬起，震动正好接上。
      FeedbackHelper.success();
      // 【V26 / V-7 确认光环】从「确定记账」那颗按钮的中心向外扩一圈。
      //
      // 位置在这里取而不是在按钮里取：越靠近 pop 的一刻坐标越准，
      // 而按钮自己的 State 在被点之后随时可能先一步销毁。
      //
      // `unawaited`：光环有 420ms 的生命，保存流程一秒都不该等它；
      // 它挂在 rootOverlay 上，这一页 pop 掉也照常走完。
      unawaited(
        showSuccessRipple(context, origin: _submitButtonCenter()),
      );
      AppToast.success(
        context,
        _isEditing ? '已更新 ￥${draft.amountText}' : '已记账 ￥${draft.amountText}',
      );
      navigator.pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorText = '保存失败：$error';
      });
    }
  }

  // ------------------------------------------------------------------ 渲染

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool isTransfer = _type == TransactionType.transfer;

    return Scaffold(
      appBar: LedgerAppBar(
        title: _isEditing ? '编辑流水' : '记一笔',
        subtitle: '填完就收手，用不上的都能省',
        // V5 二②：日期从 AppBar 挪到类型条右侧（见 _TypeBar 的 dateSlot）。
        // 它原来挤在右上角，离要改的那笔内容隔着一整个屏幕，还长着
        // 按钮的样子、紧挨着保存的位置。挪到类型条同一行之后，
        // 类型 / 日期 / 金额竖着排成一条线：先选是什么，再确认哪天，
        // 然后才输钱 —— 与手指实际走的顺序一致。
      ),
      body: SafeArea(
        top: false,
        child: Stack(
          children: <Widget>[
            Column(
              children: <Widget>[
                _TypeBar(
                  value: _type,
                  onChanged: _changeType,
                  dateSlot: _DateChip(
                    key: const ValueKey<String>('add-tx-date'),
                    label: _dateLabel(_date),
                    onTap: _pickDate,
                  ),
                ),
                // 【金额条常驻，键盘是浮层（指令 26）】
                // 以前键盘是 Column 里的一个兄弟节点，展开就往下压内容区：
                // 320 短屏上 16 个键吃掉 368px，分类/账户/备注全被挤出去，
                // 于是还得用 LayoutBuilder 量剩余高度、决定分类铺几行。
                // 现在键盘不参与布局，只是盖在内容上的一层玻璃 ——
                // 内容位置一动不动，手指落下去之前看到的东西不会先跑掉。
                DecoratedBox(
                  decoration: BoxDecoration(
                    // 【V28】贴边操作条用卡片的底色（浅 #FFF / 深 #1C1C1E），
                    // 与页面基色脱钩：底纹接管页面后，基色块会浮在纹理上像补丁。
                    color: AppTheme.surfaceCard(scheme.brightness),
                    border: Border(
                      bottom: BorderSide(
                        color: scheme.outlineVariant.withValues(alpha: 0.5),
                      ),
                    ),
                  ),
                  child: AmountDisplayBar(
                    controller: _amount,
                    errorText: _errorText,
                    expanded: !_padCollapsed,
                    onTap: _togglePad,
                  ),
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (BuildContext context, BoxConstraints viewport) {
                      // 键盘窗口要按内容区高度算，所以 Stack 本身得在
                      // LayoutBuilder 里面 —— 见 [_padWindowHeight]。
                      final bool tight = viewport.maxHeight < 420;
                      final double padWindow =
                          _padWindowHeight(viewport.maxHeight);
                      return Stack(
                        children: <Widget>[
                          // 【收起扳机在内容下面，不在内容上面（B1）】
                          // 遮罩如果盖在内容上，它会先吃掉点击：键盘展开时想点
                          // 「备注」，第一下只是把键盘收起来，第二下才轮到输入框
                          // —— 用户看到的是「键盘展开时备注点不动」。
                          // 把扳机放到内容下面，命中顺序就对了：手指落在输入框 /
                          // 分类格上，控件自己接管（它们的 onTap 里本来就带
                          // _collapsePad）；落在空白处才穿透下来收键盘。
                          if (!_padCollapsed)
                            Positioned.fill(
                              child: GestureDetector(
                                key: const ValueKey<String>('add-tx-pad-scrim'),
                                behavior: HitTestBehavior.opaque,
                                onTap: _collapsePad,
                              ),
                            ),
                          SingleChildScrollView(
                            controller: _scroll,
                            padding: EdgeInsets.only(
                              bottom: _padCollapsed ? 8 : padWindow + 8,
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                if (!_isEditing)
                                  TemplateStrip(
                                    enabled: !_saving,
                                    onApply: _applyTemplate,
                                    onSaveCurrent:
                                        _saving ? null : _saveAsTemplate,
                                  ),
                                if (!isTransfer) ...<Widget>[
                                  _sectionLabel(context, '分类'),
                                  CategorySelectorBound(
                                    type: _type == TransactionType.income
                                        ? CategoryType.income
                                        : CategoryType.expense,
                                    selectedId: _categoryId,
                                    itemSize: 46,
                                    collapsedRows: _showAllCategories
                                        ? null
                                        : (tight ? 1 : 2),
                                    onExpand: _showAllCategories
                                        ? null
                                        : () => setState(
                                              () => _showAllCategories = true,
                                            ),
                                    onCategorySelected: (CategoryModel c) {
                                      setState(() {
                                        _categoryId = c.id;
                                        _errorText = null;
                                        _padCollapsed = true;
                                      });
                                    },
                                  ),
                                ],
                                _sectionLabel(
                                  context,
                                  isTransfer ? '转出 / 转入' : '账户 / 归属',
                                ),
                                if (isTransfer)
                                  AccountSelectorBound(
                                    mode: AccountSelectorMode.transfer,
                                    selectedId: _accountId,
                                    targetAccountId: _targetAccountId,
                                    onAccountSelected: (AccountModel a) {
                                      setState(() {
                                        _accountId = a.id;
                                        if (_targetAccountId == a.id) {
                                          _targetAccountId = null;
                                        }
                                        _errorText = null;
                                        _padCollapsed = true;
                                      });
                                    },
                                    onTargetAccountSelected: (AccountModel a) {
                                      setState(() {
                                        _targetAccountId = a.id;
                                        _errorText = null;
                                        _padCollapsed = true;
                                      });
                                    },
                                  )
                                else
                                  _AccountProjectBar(
                                    accountId: _accountId,
                                    projectId: _projectId,
                                    lockedProjectId: widget.initialProjectId,
                                    onAccountPicked: (AccountModel a) {
                                      setState(() {
                                        _accountId = a.id;
                                        _errorText = null;
                                        _padCollapsed = true;
                                      });
                                    },
                                    onProjectPicked: (ProjectModel? project) {
                                      setState(() {
                                        _projectId = project?.id;
                                        _errorText = null;
                                        _padCollapsed = true;
                                      });
                                    },
                                  ),
                                if (!isTransfer && _projectId != null)
                                  ProjectTodayHint(
                                    projectId: _projectId!,
                                    draftAmountCents: _amount.cents,
                                    type: _type,
                                  ),
                                _sectionLabel(context, '备注'),
                                _NoteField(
                                  controller: _note,
                                  focusNode: _noteFocus,
                                  enabled: !_saving,
                                  categoryId: isTransfer ? null : _categoryId,
                                  onTap: _handleNoteTap,
                                ),
                                // 【V7 三：标签】放在备注之后、内容区末尾。
                                // 理由：标签是「这笔钱怎么归类」的补充说明，
                                // 和备注是同一层语义；放在分类下面会和分类
                                // 抢「主分类」的位置，让人以为标签是必填的。
                                TagField(
                                  tags: _tags,
                                  enabled: !_saving,
                                  onAdd: _openTagPicker,
                                  onRemove: _removeTag,
                                ),
                                const SizedBox(height: 8),
                              ],
                            ),
                          ),
                          // 压暗只是一层视觉，不拦指针：拦了就会把「点备注」
                          // 变成两次点击（先收键盘、再聚焦）。真正的收起扳机
                          // 在这一层的下面，见上面的 add-tx-pad-scrim。
                          //
                          // 【跟动（A5）】这一层常驻、只改透明度：原先用
                          // `if (!_padCollapsed)` 直接摘掉节点，键盘还在往上滑、
                          // 底下的压暗已经没了，画面像闪了一下。常驻 + 补间后，
                          // 压暗和面板走同一条时间线，收尾一起结束。
                          Positioned.fill(
                            child: IgnorePointer(
                              child: AnimatedOpacity(
                                // 有 key 才能被测试按住：这一层常驻树里，
                                // 只能从 opacity 判断它有没有跟上键盘。
                                key: const ValueKey<String>('add-tx-pad-dim'),
                                opacity: _padCollapsed ? 0 : 1,
                                duration: motionDuration(
                                  context,
                                  AppTheme.motionBase,
                                ),
                                curve: AppTheme.motionCurve,
                                child: ColoredBox(
                                  color: Colors.black.withValues(alpha: 0.2),
                                ),
                              ),
                            ),
                          ),
                          // 键盘浮层：从底部滑上来，收起时滑出 Stack 下沿被裁掉。
                          //
                          // 它挂在内容区这个 Stack 上（不是整页 Stack）：窗口高度
                          // 要按内容区高度收敛，矮屏上键盘整高会盖住备注，
                          // 收窄成 [_kPadMinWindow] 到整高之间的窗口，超出部分可滚。
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: IgnorePointer(
                              ignoring: _padCollapsed,
                              child: AnimatedSlide(
                                offset: _padCollapsed
                                    ? const Offset(0, 1)
                                    : Offset.zero,
                                duration: motionDuration(
                                  context,
                                  AppTheme.motionPage,
                                ),
                                curve: AppTheme.motionCurve,
                                child: AnimatedOpacity(
                                  opacity: _padCollapsed ? 0 : 1,
                                  duration: motionDuration(
                                    context,
                                    AppTheme.motionBase,
                                  ),
                                  child: Material(
                                    // 键盘是盖在内容上的实体，不能透；
                                    // 用卡片底色，与上面金额条是同一张纸。
                                    color:
                                        AppTheme.surfaceCard(scheme.brightness),
                                    elevation: 8,
                                    shadowColor:
                                        Colors.black.withValues(alpha: 0.4),
                                    child: padWindow >= _kPadHeight
                                        ? _buildKeypad()
                                        : ConstrainedBox(
                                            constraints: BoxConstraints(
                                              maxHeight: padWindow,
                                            ),
                                            child: SingleChildScrollView(
                                              child: _buildKeypad(),
                                            ),
                                          ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      // 【提交条：全宽、常驻、压在键盘下方（指令 26）】
      // 以前落库是键盘第 16 个键的职责，想收键盘的人一按就把账记了。
      // 现在提交只在这条按钮上，键盘主键只剩 "="（把算式折叠成结果）。
      bottomNavigationBar: _buildSubmitBar(context),
    );
  }

  /// 键盘本体。正常屏整高铺开，矮屏由外层 [ConstrainedBox] 收窗口。
  Widget _buildKeypad() {
    return CustomKeypad(
      controller: _amount,
      rowHeight: _kPadRowHeight,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      enabled: !_saving,
      onFold: _handleFold,
    );
  }

  /// 底部提交条。两级提交（V12 批 0）。
  ///
  /// 【为什么分两级】键盘展开时，用户刚敲完金额，下一个动作九成是
  /// 「选分类 / 选账户 / 写备注」，不是「立刻落库」。而这条按钮原先只有
  /// 一个语义（记账），想收起键盘得去点金额条右侧那个 24px 的箭头 ——
  /// 按钮说的和用户想做的正好相反，这就是别扭的来源。
  ///
  /// 现在按 [_padCollapsed] 分两支：键盘展开且金额 > 0 时它叫「确定金额」，
  /// 按下去只折叠算式 + 收起键盘 + 把内容区拉回顶部，**不落库、不弹已保存**；
  /// 收起之后同一条按钮变成「确定记账」，第二步才真正写库。
  ///
  /// 【key 不变】仍是 add-tx-submit。现有测试只断言它存在，没有一处
  /// 「键盘展开时点它并期望落库」；换 key 只会把三处断言全改一遍。
  ///
  /// 金额还没输（或输成 0）时置灰，因为那时候点下去只能弹一句
  /// 「请输入大于 0 的金额」—— 灰按钮本身就是提示，比先按再挨骂好。
  /// 账户 / 分类这些没选**不**置灰：按钮亮着，点下去才把红字顶在金额下面
  /// 并展开键盘，用户知道该补哪一步；一进来就全灰会让人以为页面坏了。
  Widget _buildSubmitBar(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
        decoration: BoxDecoration(
          color: AppTheme.surfaceCard(scheme.brightness),
          border: Border(
            top:
                BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
          ),
        ),
        child: ListenableBuilder(
          listenable: _amount,
          builder: (BuildContext context, Widget? _) {
            final int? cents = _amount.cents;
            final bool hasAmount = cents != null && cents > 0;
            // 第一级只在「键盘正开着 + 有金额」时出现。金额为 0 时键盘
            // 虽然也能展开，但那时候「确定金额」收起来没有任何意义 ——
            // 用户手里还没有金额，收起来只会让他再点一次。
            final bool confirming = !_padCollapsed && hasAmount;
            final String action =
                confirming ? '确定金额' : (_isEditing ? '保存修改' : '确定记账');
            final String label =
                hasAmount ? '$action · ￥${Money.formatCents(cents)}' : action;
            return SizedBox(
              key: _submitKey,
              height: 50,
              width: double.infinity,
              child: FilledButton(
                key: const ValueKey<String>('add-tx-submit'),
                onPressed: _saving || !hasAmount
                    ? null
                    : (confirming ? _confirmAmount : _save),
                child: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(label),
              ),
            );
          },
        ),
      ),
    );
  }

  /// 按钮中心在 rootOverlay 坐标系里的位置（V26 / V-7）。
  ///
  /// 光环挂在 rootOverlay 上，所以起点必须换算到同一个坐标系 —— 直接用
  /// `localToGlobal(Offset.zero)` 得到的是全屏坐标，浮层一旦有偏移就会偏。
  /// 取不到（按钮还没布局过）就退回屏幕中下方，读起来仍是「从操作区发出」。
  Offset _submitButtonCenter() {
    final OverlayState? overlay = Overlay.maybeOf(context, rootOverlay: true);
    final RenderObject? button = _submitKey.currentContext?.findRenderObject();
    final RenderObject? root = overlay?.context.findRenderObject();
    if (button is RenderBox && root is RenderBox) {
      return button.localToGlobal(Offset.zero, ancestor: root) +
          button.size.center(Offset.zero);
    }
    final Size screen = MediaQuery.sizeOf(context);
    return Offset(screen.width / 2, screen.height * 0.78);
  }

  Widget _sectionLabel(BuildContext context, String text) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          letterSpacing: 0.4,
        ),
      ),
    );
  }

  static String _dateLabel(DateTime date) {
    final DateTime now = DateTime.now();
    final bool sameDay =
        date.year == now.year && date.month == now.month && date.day == now.day;
    if (sameDay) return '今天';
    return '${date.month}月${date.day}日';
  }
}

/// 支出 / 收入 / 转账 三档切换。
///
/// 用自绘的三等分条而不是 SegmentedButton：后者的内边距会随文字长度变化，
/// 三档之间宽度不齐，切档时文字会横向抖一下。
class _TypeBar extends StatelessWidget {
  const _TypeBar({
    required this.value,
    required this.onChanged,
    required this.dateSlot,
  });

  final TransactionType value;
  final ValueChanged<TransactionType> onChanged;

  /// 类型条右侧的日期位（V5 二②）。
  ///
  /// 由外层构造后传进来，而不是在这里 `_pickDate`：类型条是纯展示
  /// 组件，不持有日期状态。
  final Widget dateSlot;

  @override
  Widget build(BuildContext context) {
    // 左右 14 → 16：键盘、提交条、段落标签都是 16，只有这一行缩了 2px，
    // 一眼看不出，但三档类型按钮与金额条会差半个像素的左边线。
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
      child: Row(
        children: <Widget>[
          Expanded(
            child: _button(
              context,
              type: TransactionType.expense,
              label: '支出',
              icon: Icons.arrow_upward_rounded,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _button(
              context,
              type: TransactionType.income,
              label: '收入',
              icon: Icons.arrow_downward_rounded,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _button(
              context,
              type: TransactionType.transfer,
              label: '转账',
              icon: Icons.swap_horiz_rounded,
            ),
          ),
          const SizedBox(width: 10),
          dateSlot,
        ],
      ),
    );
  }

  Widget _button(
    BuildContext context, {
    required TransactionType type,
    required String label,
    required IconData icon,
  }) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool selected = type == value;

    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        key: ValueKey<String>('tx-type-${type.value}'),
        borderRadius: BorderRadius.circular(AppTheme.radiusField),
        onTap: () => onChanged(type),
        child: AnimatedContainer(
          // 切档是「手指还停在屏幕上」的反馈，走 motionFast；早先这里
          // 写死 140ms，绕开了 AppTheme 的档位表。
          duration: motionDuration(context, AppTheme.motionFast),
          height: 44,
          decoration: BoxDecoration(
            color: selected
                ? scheme.primary.withValues(alpha: 0.10)
                // 未选中的两档和键盘按键同一档：都是「页面上一块可按的东西」。
                // 早先取 insetFill + α0.42，深色下算出来 #1A1D22，压在 #0F1115
                // 上只差 11 阶，三档类型条看起来只剩中间那档是按钮。
                : AppTheme.surfaceRaised(Theme.of(context).brightness),
            borderRadius: BorderRadius.circular(AppTheme.radiusField),
            // 宽度固定 1：border 宽度参与布局，1→1.5 在补间里会让文字
            // 有半像素抖动。选中态靠颜色与底色区分就够了。
            // 未选中走 hairline —— 深色下这三块槽色自己就立得住，再描一圈
            // 灰边只会把类型条画成三个框。
            border: Border.fromBorderSide(
              selected
                  ? BorderSide(
                      color: scheme.primary.withValues(alpha: 0.9),
                    )
                  : AppTheme.hairlineBorder(scheme, alpha: 0.5),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(
                icon,
                size: AppTheme.iconSm,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: selected ? scheme.primary : scheme.onSurface,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 类型条右端的日期胶囊（V5 二②）。
///
/// 为什么不做成 AppBar 上那种 TextButton：那一行现在只剩标题和返回，
/// 日期要跟类型待在一起读起来才像一句「哪天记的一笔什么」。
/// 尺寸按最窄的 320 屏算过：三档类型各留 69，日期占 56，
/// 「12月31日」也不会把类型挤到换行。
class _DateChip extends StatelessWidget {
  const _DateChip({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Semantics(
      button: true,
      label: '记账日期 ' + label,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.radiusField),
        onTap: onTap,
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          // 圆角跟类型条同是 12：两个控件并排，半径差 2 时上边缘的
          // 弧线看得出来不是一条线。描边走 hairline —— 深色下这块
          // 槽色自己就能立住，再加 1px 灰边像给标签画了个框。
          decoration: AppTheme.insetDecoration(scheme, radius: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                Icons.expand_more_rounded,
                size: AppTheme.iconXs,
                color: scheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 账户 + 归属的胶囊条。
///
/// 【为什么合成一行】改之前账户是横滑 chip 行、归属是另一条横滑 chip 行，
/// 两条各占 44 高加标题，首屏一半预算花在两个「只选一次」的字段上。
/// 合并成两个胶囊后：默认态只显示「现金」「个人日常」两个词，
/// 点开才是完整列表 —— 选过一次的东西不该一直占着版面。
class _AccountProjectBar extends ConsumerWidget {
  const _AccountProjectBar({
    required this.accountId,
    required this.projectId,
    required this.lockedProjectId,
    required this.onAccountPicked,
    required this.onProjectPicked,
  });

  final String? accountId;
  final String? projectId;

  /// 非空表示归属被入口锁死，只展示不给点。
  final String? lockedProjectId;

  final ValueChanged<AccountModel> onAccountPicked;
  final ValueChanged<ProjectModel?> onProjectPicked;

  /// 「个人日常」在弹窗里的哨兵 id。
  static const String _kPersonalPickId = '__personal__';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<AccountModel> accounts = ref
        .watch(accountListNotifierProvider)
        .maybeWhen(
          data: (List<AccountModel> all) =>
              all.where((AccountModel a) => a.isActive).toList(growable: false),
          orElse: () => const <AccountModel>[],
        );
    final List<ProjectModel> projects = ref
        .watch(projectListNotifierProvider)
        .maybeWhen(
          data: (List<ProjectModel> all) =>
              all.where((ProjectModel p) => p.isActive).toList(growable: false),
          orElse: () => const <ProjectModel>[],
        );

    AccountModel? current;
    for (final AccountModel account in accounts) {
      if (account.id == accountId) {
        current = account;
        break;
      }
    }

    ProjectModel? currentProject;
    for (final ProjectModel project in projects) {
      if (project.id == projectId) {
        currentProject = project;
        break;
      }
    }

    final String? locked = lockedProjectId;
    final ProjectModel? lockedProject = locked == null
        ? null
        : ref.watch(projectByIdProvider(locked)).valueOrNull;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        children: <Widget>[
          Flexible(
            child: QuickPickPill(
              key: const ValueKey<String>('add-tx-account-pill'),
              label: current?.name ?? '选择账户',
              icon: current?.icon,
              fallbackIcon: Icons.account_balance_wallet_outlined,
              placeholder: current == null,
              onTap: () async {
                if (accounts.isEmpty) {
                  AppToast.info(context, '还没有可用账户，先去「账户管理」建一个');
                  return;
                }
                final AccountModel? picked =
                    await showQuickPickSheet<AccountModel>(
                  context: context,
                  title: '选账户',
                  selected: current,
                  items: <QuickPickItem<AccountModel>>[
                    for (final AccountModel account in accounts)
                      QuickPickItem<AccountModel>(
                        id: account.id,
                        value: account,
                        label: account.name,
                        icon: account.icon,
                        fallbackIcon: Icons.account_balance_wallet_outlined,
                        hint: account.balanceText,
                      ),
                  ],
                );
                if (picked != null) onAccountPicked(picked);
              },
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: lockedProject != null
                // 锁定态：只读展示，不给切换。从项目详情页点进来又改归属，
                // 等于在这笔账上撒谎 —— 用户想看别的项目就该去那个项目页面记。
                ? QuickPickPill(
                    key: const ValueKey<String>('add-tx-locked-project'),
                    label: lockedProject.name,
                    icon: 'project',
                    fallbackIcon: Icons.lock_outline_rounded,
                    onTap: () => AppToast.info(context, '这笔账的归属由入口决定'),
                  )
                : QuickPickPill(
                    key: const ValueKey<String>('add-tx-project-pill'),
                    label: currentProject?.name ?? kPersonalChipLabel,
                    icon: currentProject == null ? 'personal' : 'project',
                    fallbackIcon: Icons.folder_outlined,
                    placeholder: currentProject == null,
                    onTap: () async {
                      // 用 id 字符串承载结果：「个人日常」不是「没选」，
                      // 但它的项目 id 是 null，而 null 又必须留给「用户取消」。
                      // 两者混在一个可空值里，关掉弹窗就会被当成选了个人日常。
                      final String? picked = await showQuickPickSheet<String>(
                        context: context,
                        title: '归属到',
                        selected: currentProject?.id ?? _kPersonalPickId,
                        emptyHint: '还没有项目，去「项目看板」新建一个',
                        items: <QuickPickItem<String>>[
                          const QuickPickItem<String>(
                            id: 'personal',
                            value: _kPersonalPickId,
                            label: kPersonalChipLabel,
                            icon: 'personal',
                            fallbackIcon: Icons.person_outline_rounded,
                            hint: '不计入任何项目',
                          ),
                          for (final ProjectModel project in projects)
                            QuickPickItem<String>(
                              id: project.id,
                              value: project.id,
                              label: project.name,
                              icon: 'project',
                              fallbackIcon: Icons.folder_outlined,
                              hint: project.initialInvestmentText,
                            ),
                        ],
                      );
                      if (picked == null) return;
                      if (picked == _kPersonalPickId) {
                        onProjectPicked(null);
                        return;
                      }
                      for (final ProjectModel project in projects) {
                        if (project.id == picked) {
                          onProjectPicked(project);
                          return;
                        }
                      }
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// 备注输入 + 最近用过的备注。
///
/// 【为什么最近备注不做成 DAO 查询】记账页要秒开，为一个联想词多打一次
/// 数据库、多一个 await，首帧就要等它。当前视角下已经加载好的流水列表里
/// 就带着 note，从内存里取最近几条足够用。
class _NoteField extends ConsumerStatefulWidget {
  const _NoteField({
    required this.controller,
    required this.enabled,
    this.focusNode,
    this.categoryId,
    this.onTap,
  });

  final TextEditingController controller;

  /// 由页面持有：收起自定义键盘会触发重建，焦点必须是同一个节点，
  /// 否则刚点亮的输入框会被那次重建冲掉。
  final FocusNode? focusNode;

  final bool enabled;

  /// 当前选中的分类：用来把这个分类下最常写的备注排到前面。
  final String? categoryId;

  /// 备注框被点中：外层据此收起自定义键盘。
  final VoidCallback? onTap;

  @override
  ConsumerState<_NoteField> createState() => _NoteFieldState();
}

class _NoteFieldState extends ConsumerState<_NoteField> {
  static const int _kMaxSuggestions = 4;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final List<String> suggestions = _suggestNotes();

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          TextField(
            key: const ValueKey<String>('add-tx-note-field'),
            controller: widget.controller,
            focusNode: widget.focusNode,
            enabled: widget.enabled,
            onTap: widget.onTap,
            maxLength: 40,
            textInputAction: TextInputAction.done,
            style: Theme.of(context).textTheme.bodyMedium,
            decoration: InputDecoration(
              hintText: '写点什么，以后翻流水一眼认得出',
              counterText: '',
              isDense: true,
              filled: true,
              fillColor: AppTheme.insetFill(scheme),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                borderSide: BorderSide.none,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                borderSide: BorderSide.none,
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                borderSide: BorderSide(color: scheme.primary, width: 1.5),
              ),
            ),
          ),
          if (suggestions.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final String note in suggestions)
                  InkWell(
                    key: ValueKey<String>('add-tx-note-suggest-$note'),
                    borderRadius: BorderRadius.circular(AppTheme.radiusPill),
                    onTap: () {
                      // 直接赋 text 会把 selection 重置到开头（默认 -1），
                      // 而且不触发 onChanged；补一个 collapsed 到末尾，
                      // 顺便收系统键盘 —— 点联想词的意思是「我写完了」。
                      widget.controller.value = TextEditingValue(
                        text: note,
                        selection: TextSelection.collapsed(
                          offset: note.length,
                        ),
                      );
                      FocusScope.of(context).unfocus();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.raisedFill(scheme),
                        borderRadius:
                            BorderRadius.circular(AppTheme.radiusPill),
                      ),
                      child: Text(
                        note,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            Theme.of(context).textTheme.labelMedium?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// 备注联想：先给「当前分类下最常写的」，再补「最近写过的」。
  ///
  /// 只按最近取有个毛病：分类切到「进货」，联想里却还挂着上周的「打车」，
  /// 点一下就把备注填错。所以分两轮 —— 第一轮只认同分类的，按出现次数
  /// 排序；不满 4 条再按最近补其他分类的，让刚开始用的人也有东西可点。
  /// 全部从内存里已加载的流水取，不打库。
  List<String> _suggestNotes() {
    final List<TransactionModel>? list =
        ref.watch(transactionListNotifierProvider).valueOrNull;
    if (list == null || list.isEmpty) return const <String>[];

    final String? categoryId = widget.categoryId;
    final Map<String, int> sameCategory = <String, int>{};
    final List<String> recentOrder = <String>[];

    for (final TransactionModel tx in list) {
      final String note = (tx.note ?? '').trim();
      if (note.isEmpty || note.length > 12) continue;
      if (!recentOrder.contains(note)) recentOrder.add(note);
      if (categoryId != null && tx.categoryId == categoryId) {
        sameCategory[note] = (sameCategory[note] ?? 0) + 1;
      }
    }

    final List<String> ranked = sameCategory.keys.toList()
      ..sort((String a, String b) {
        final int byCount = sameCategory[b]!.compareTo(sameCategory[a]!);
        if (byCount != 0) return byCount;
        return recentOrder.indexOf(a).compareTo(recentOrder.indexOf(b));
      });

    final List<String> out = <String>[];
    for (final String note in ranked) {
      if (out.length >= _kMaxSuggestions) break;
      out.add(note);
    }
    for (final String note in recentOrder) {
      if (out.length >= _kMaxSuggestions) break;
      if (out.contains(note)) continue;
      out.add(note);
    }
    return out;
  }
}
