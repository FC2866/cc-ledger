/// 「聊聊」模块的统一出口。
///
/// 只导出外部真正需要的东西：页面、控制器、模型。卡片组件留给页面自己用，
/// 别的地方没有必要直接 new 一张待记账卡。
library;

export 'domain/models/assistant_message.dart';
export 'domain/models/cleaning_candidate.dart';
export 'domain/models/insight_card_data.dart';
export 'domain/models/parsed_intent.dart';
export 'domain/models/transfer_draft.dart';
export 'domain/models/tx_draft_item.dart';
export 'domain/parsers/amount_cents_parser.dart';
export 'domain/parsers/enhanced_intent_client.dart';
export 'domain/parsers/local_rule_parser.dart';
export 'domain/services/assistant_commit_service.dart';
export 'domain/services/assistant_query_service.dart';
export 'presentation/controllers/assistant_controller.dart';
export 'presentation/screens/ai_assistant_screen.dart';
export 'presentation/widgets/assistant_input_bar.dart';
export 'presentation/widgets/message_bubble.dart';
export 'presentation/widgets/query_result_card.dart';
export 'presentation/widgets/quick_action_chips.dart';
export 'presentation/widgets/transfer_flow_card.dart';
export 'presentation/widgets/tx_draft_card.dart';
