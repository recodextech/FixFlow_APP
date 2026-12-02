/// Contractor subscription models (payment-engine `/subscription/*`).
///
/// A monthly plan and each add-on pack start on the day they are paid for
/// and last one month, each with its own jobs. Creating a process uses one
/// job, from whichever ends soonest.
library;

class PlanKind {
  static const subscription = 'SUBSCRIPTION';
  static const addon = 'ADDON';
}

class SubscriptionStatus {
  static const active = 'ACTIVE';
  static const ended = 'ENDED';
}

double _toDouble(dynamic value) {
  if (value is num) return value.toDouble();
  return double.tryParse('$value') ?? 0;
}

int _toInt(dynamic value) {
  if (value is num) return value.toInt();
  return int.tryParse('$value') ?? 0;
}

/// Accepts unix milliseconds (the backend's format) or an ISO-8601 string.
DateTime? _toDate(dynamic value) {
  if (value == null) return null;
  if (value is num) {
    if (value <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(value.toInt(), isUtc: true);
  }
  final text = '$value'.trim();
  if (text.isEmpty) return null;
  final millis = int.tryParse(text);
  if (millis != null) {
    return millis <= 0
        ? null
        : DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);
  }
  return DateTime.tryParse(text);
}

class Plan {
  final String id;
  final String code;
  final String kind;
  final String name;
  final double price;
  final String currency;
  final int jobLimit;

  const Plan({
    required this.id,
    required this.code,
    required this.kind,
    required this.name,
    required this.price,
    required this.currency,
    required this.jobLimit,
  });

  bool get isFree => price <= 0;
  bool get isAddon => kind.toUpperCase() == PlanKind.addon;

  factory Plan.fromJson(Map<String, dynamic> json) {
    return Plan(
      id: json['id']?.toString() ?? '',
      code: json['code']?.toString() ?? '',
      kind: json['kind']?.toString() ?? PlanKind.subscription,
      name: json['name']?.toString() ?? json['code']?.toString() ?? '',
      price: _toDouble(json['price']),
      currency: json['currency']?.toString() ?? '',
      jobLimit: _toInt(json['job_limit']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'code': code,
    'kind': kind,
    'name': name,
    'price': price,
    'currency': currency,
    'job_limit': jobLimit,
  };
}

/// The plan as it was when the subscription was bought.
class PlanSnapshot {
  final String code;
  final double price;
  final String currency;
  final int jobLimit;

  const PlanSnapshot({
    required this.code,
    required this.price,
    required this.currency,
    required this.jobLimit,
  });

  factory PlanSnapshot.fromJson(Map<String, dynamic> json) {
    return PlanSnapshot(
      code: json['code']?.toString() ?? '',
      price: _toDouble(json['price']),
      currency: json['currency']?.toString() ?? '',
      jobLimit: _toInt(json['job_limit']),
    );
  }

  Map<String, dynamic> toJson() => {
    'code': code,
    'price': price,
    'currency': currency,
    'job_limit': jobLimit,
  };
}

/// An add-on pack: extra jobs for one month from the day it was bought.
class AddonPack {
  final String id;
  final PlanSnapshot plan;
  final DateTime? periodEnd;
  final int remainingJobs;

  const AddonPack({
    required this.id,
    required this.plan,
    this.periodEnd,
    required this.remainingJobs,
  });

  factory AddonPack.fromJson(Map<String, dynamic> json) {
    final planJson = json['plan'];
    return AddonPack(
      id: json['id']?.toString() ?? '',
      plan: planJson is Map<String, dynamic>
          ? PlanSnapshot.fromJson(planJson)
          : const PlanSnapshot(code: '', price: 0, currency: '', jobLimit: 0),
      periodEnd: _toDate(json['period_end']),
      remainingJobs: _toInt(json['remaining_jobs']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'plan': plan.toJson(),
    'period_end': periodEnd?.millisecondsSinceEpoch,
    'remaining_jobs': remainingJobs,
  };
}

/// A card payment (PayHere) that renews the monthly plan each month.
class AutoRenew {
  final String provider;
  final String planCode;
  final double amount;
  final String currency;

  /// Next charge date, when PayHere has told us.
  final DateTime? nextDate;

  const AutoRenew({
    required this.provider,
    required this.planCode,
    required this.amount,
    required this.currency,
    this.nextDate,
  });

  /// The next charge date when it is still ahead, null otherwise. PayHere
  /// sends the date of the charge it is about to make; the sandbox charges a
  /// test renewal straight away and sends today's date, which would read as
  /// "renews today" for a month that is already paid.
  DateTime? upcomingDate({DateTime? now}) {
    final next = nextDate;
    if (next == null) return null;
    final today = now ?? DateTime.now();
    final nextDay = DateTime(next.year, next.month, next.day);
    final todayDay = DateTime(today.year, today.month, today.day);
    return nextDay.isAfter(todayDay) ? next : null;
  }

  factory AutoRenew.fromJson(Map<String, dynamic> json) {
    final next = json['next_date']?.toString() ?? '';
    return AutoRenew(
      provider: json['provider']?.toString() ?? '',
      planCode: json['plan_code']?.toString() ?? '',
      amount: _toDouble(json['amount']),
      currency: json['currency']?.toString() ?? '',
      nextDate: next.isEmpty ? null : DateTime.tryParse(next),
    );
  }

  Map<String, dynamic> toJson() => {
    'provider': provider,
    'plan_code': planCode,
    'amount': amount,
    'currency': currency,
    if (nextDate != null)
      'next_date': nextDate!.toIso8601String().substring(0, 10),
  };
}

class Subscription {
  final String id;
  final String status;
  final PlanSnapshot plan;
  final DateTime? currentPeriodStart;
  final DateTime? currentPeriodEnd;

  /// Jobs included by the monthly plan.
  final int jobLimit;

  /// Jobs the active add-on packs came with.
  final int addonJobs;

  /// Jobs left to post: the plan's and the add-on packs' together.
  final int remainingJobs;

  /// Reference to write on bank transfers, e.g. AA1111111.
  final String paymentReference;

  /// Months already paid for after the current one.
  final int prepaidPeriods;

  final List<AddonPack> addons;

  /// The card payment renewing the monthly plan, null when it doesn't renew.
  final AutoRenew? autoRenew;

  /// Whether plans and add-ons can be paid by card (PayHere).
  final bool cardPayments;

  const Subscription({
    required this.id,
    required this.status,
    required this.plan,
    this.currentPeriodStart,
    this.currentPeriodEnd,
    required this.jobLimit,
    this.addonJobs = 0,
    required this.remainingJobs,
    this.paymentReference = '',
    this.prepaidPeriods = 0,
    this.addons = const [],
    this.autoRenew,
    this.cardPayments = false,
  });

  int get totalJobs => jobLimit + addonJobs;
  int get usedJobs => (totalJobs - remainingJobs).clamp(0, totalJobs);
  bool get isActive => status.toUpperCase() == SubscriptionStatus.active;
  bool get isFree => plan.price <= 0;

  factory Subscription.fromJson(Map<String, dynamic> json) {
    final planJson = json['plan'];
    final plan = planJson is Map<String, dynamic>
        ? PlanSnapshot.fromJson(planJson)
        : const PlanSnapshot(code: '', price: 0, currency: '', jobLimit: 0);
    final addonsJson = json['addons'];
    final autoRenewJson = json['auto_renew'];
    return Subscription(
      id: json['id']?.toString() ?? '',
      status: json['status']?.toString() ?? '',
      plan: plan,
      currentPeriodStart: _toDate(json['current_period_start']),
      currentPeriodEnd: _toDate(json['current_period_end']),
      jobLimit: json.containsKey('job_limit')
          ? _toInt(json['job_limit'])
          : plan.jobLimit,
      addonJobs: _toInt(json['addon_jobs']),
      remainingJobs: _toInt(json['remaining_jobs']),
      paymentReference: json['payment_reference']?.toString() ?? '',
      prepaidPeriods: _toInt(json['prepaid_periods']),
      addons: addonsJson is List
          ? addonsJson
                .whereType<Map<String, dynamic>>()
                .map(AddonPack.fromJson)
                .toList()
          : const [],
      autoRenew: autoRenewJson is Map<String, dynamic>
          ? AutoRenew.fromJson(autoRenewJson)
          : null,
      cardPayments: json['card_payments'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'status': status,
    'plan': plan.toJson(),
    'current_period_start': currentPeriodStart?.millisecondsSinceEpoch,
    'current_period_end': currentPeriodEnd?.millisecondsSinceEpoch,
    'job_limit': jobLimit,
    'addon_jobs': addonJobs,
    'remaining_jobs': remainingJobs,
    'payment_reference': paymentReference,
    'prepaid_periods': prepaidPeriods,
    'addons': addons.map((a) => a.toJson()).toList(),
    'auto_renew': autoRenew?.toJson(),
    'card_payments': cardPayments,
  };
}

/// Sample data used when payment-engine isn't reachable, so the screens can
/// still be rendered during development.
class SubscriptionSamples {
  static const plans = [
    Plan(
      id: 'sample-free',
      code: 'FREE',
      kind: PlanKind.subscription,
      name: 'Free',
      price: 0,
      currency: 'LKR',
      jobLimit: 2,
    ),
    Plan(
      id: 'sample-starter',
      code: 'STARTER',
      kind: PlanKind.subscription,
      name: 'Starter',
      price: 990,
      currency: 'LKR',
      jobLimit: 8,
    ),
    Plan(
      id: 'sample-growth',
      code: 'GROWTH',
      kind: PlanKind.subscription,
      name: 'Growth',
      price: 1990,
      currency: 'LKR',
      jobLimit: 20,
    ),
    Plan(
      id: 'sample-pro',
      code: 'PRO',
      kind: PlanKind.subscription,
      name: 'Pro',
      price: 3990,
      currency: 'LKR',
      jobLimit: 50,
    ),
    Plan(
      id: 'sample-business',
      code: 'BUSINESS',
      kind: PlanKind.subscription,
      name: 'Business',
      price: 7990,
      currency: 'LKR',
      jobLimit: 120,
    ),
  ];

  static const addons = [
    Plan(
      id: 'sample-addon-5',
      code: 'ADDON_5',
      kind: PlanKind.addon,
      name: '5 extra jobs',
      price: 650,
      currency: 'LKR',
      jobLimit: 5,
    ),
    Plan(
      id: 'sample-addon-15',
      code: 'ADDON_15',
      kind: PlanKind.addon,
      name: '15 extra jobs',
      price: 1650,
      currency: 'LKR',
      jobLimit: 15,
    ),
  ];

  static Subscription subscription() {
    final now = DateTime.now().toUtc();
    return Subscription(
      id: 'sample-subscription',
      status: SubscriptionStatus.active,
      plan: const PlanSnapshot(
        code: 'FREE',
        price: 0,
        currency: 'LKR',
        jobLimit: 2,
      ),
      currentPeriodStart: now.subtract(const Duration(days: 10)),
      currentPeriodEnd: now.add(const Duration(days: 20)),
      jobLimit: 2,
      addonJobs: 0,
      remainingJobs: 1,
      paymentReference: 'AA1111111',
    );
  }
}
