class Poll {
  final String id;
  final String title;
  final String? description;
  final String type; // election, referendum, survey
  final List<PollOption> options;
  final List<SurveyQuestion>? questions; // For survey type
  final List<String> tags;
  final String? endAt;

  final String? referendumQuestion;
  final double? referendumThreshold;
  final String? electionQuestion;
  final bool hasVoted;
  final bool isBinding;
  final String? participationStatus;

  Poll({
    required this.id,
    required this.title,
    this.description,
    required this.type,
    required this.options,
    this.questions,
    required this.tags,
    this.endAt,
    this.referendumQuestion,
    this.referendumThreshold,
    this.electionQuestion,
    this.hasVoted = false,
    this.isBinding = false,
    this.participationStatus,
  });

  bool get isSurvey =>
      type == 'survey' && questions != null && questions!.isNotEmpty;

  bool get isClosed {
    final status = participationStatus?.trim().toLowerCase();
    if (status == 'closed' || status == 'cancelled') return true;
    if (endAt == null || endAt!.isEmpty) return false;
    final parsed = DateTime.tryParse(endAt!);
    if (parsed == null) return false;
    return !parsed.toUtc().isAfter(DateTime.now().toUtc());
  }

  bool get isActive => !isClosed;

  factory Poll.fromJson(Map<String, dynamic> json) {
    List<SurveyQuestion>? questions;
    if (json['questions'] != null) {
      questions = (json['questions'] as List)
          .map((q) => SurveyQuestion.fromJson(q))
          .toList();
    }

    return Poll(
      id: json['id'],
      title: json['title'],
      description: json['description'],
      type: json['type'],
      options: (json['options'] as List? ?? [])
          .map((opt) => PollOption.fromJson(opt))
          .toList(),
      questions: questions,
      tags: List<String>.from(json['tags'] ?? []),
      endAt: json['end_at'],
      referendumQuestion: json['referendum_question'],
      referendumThreshold: json['referendum_threshold'] != null
          ? (json['referendum_threshold'] as num).toDouble()
          : null,
      electionQuestion: json['election_question'],
      participationStatus: json['status']?.toString(),
    );
  }
}

class PollOption {
  final String id;
  final String text;
  final int displayOrder;

  PollOption({
    required this.id,
    required this.text,
    required this.displayOrder,
  });

  factory PollOption.fromJson(Map<String, dynamic> json) {
    return PollOption(
      id: json['id'],
      text: json['text'],
      displayOrder: json['display_order'] is String
          ? int.tryParse(json['display_order']) ?? 0
          : json['display_order'] ?? 0,
    );
  }
}

class SurveyQuestion {
  final String id;
  final String questionText;
  final String
  questionType; // single_choice, multiple_choice, text, rating_scale, ranked_choice
  final bool required;
  final int displayOrder;
  final Map<String, dynamic> config;
  final List<QuestionOption> options;

  SurveyQuestion({
    required this.id,
    required this.questionText,
    required this.questionType,
    required this.required,
    required this.displayOrder,
    required this.config,
    required this.options,
  });

  factory SurveyQuestion.fromJson(Map<String, dynamic> json) {
    final displayOrderValue =
        json['displayOrder'] ?? json['display_order'] ?? 0;
    return SurveyQuestion(
      id: json['id'],
      questionText: json['questionText'] ?? json['question_text'],
      questionType: json['questionType'] ?? json['question_type'],
      required: json['required'] ?? true,
      displayOrder: displayOrderValue is String
          ? int.tryParse(displayOrderValue) ?? 0
          : displayOrderValue,
      config: Map<String, dynamic>.from(json['config'] ?? {}),
      options: (json['options'] as List? ?? [])
          .map((opt) => QuestionOption.fromJson(opt))
          .toList(),
    );
  }
}

class QuestionOption {
  final String id;
  final String optionText;
  final int displayOrder;

  QuestionOption({
    required this.id,
    required this.optionText,
    required this.displayOrder,
  });

  factory QuestionOption.fromJson(Map<String, dynamic> json) {
    final displayOrderValue =
        json['displayOrder'] ?? json['display_order'] ?? 0;
    return QuestionOption(
      id: json['id'],
      optionText: json['optionText'] ?? json['option_text'],
      displayOrder: displayOrderValue is String
          ? int.tryParse(displayOrderValue) ?? 0
          : displayOrderValue,
    );
  }
}

class QuestionResponseData {
  final String questionId;
  final String? selectedOptionId;
  final List<String>? selectedOptionIds;
  final String? textResponse;
  final int? ratingValue;
  final List<String>? rankedOptionIds;

  QuestionResponseData({
    required this.questionId,
    this.selectedOptionId,
    this.selectedOptionIds,
    this.textResponse,
    this.ratingValue,
    this.rankedOptionIds,
  });

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{'questionId': questionId};
    if (selectedOptionId != null) map['selectedOptionId'] = selectedOptionId;
    if (selectedOptionIds != null) map['selectedOptionIds'] = selectedOptionIds;
    if (textResponse != null) map['textResponse'] = textResponse;
    if (ratingValue != null) map['ratingValue'] = ratingValue;
    if (rankedOptionIds != null) map['rankedOptionIds'] = rankedOptionIds;
    return map;
  }
}
