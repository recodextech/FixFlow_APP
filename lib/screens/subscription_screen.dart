import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:payhere_mobilesdk_flutter/payhere_mobilesdk_flutter.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../models/subscription.dart';
import '../providers/language_provider.dart';
import '../services/api_service.dart';
import '../services/preferences_service.dart';
import '../services/subscription_store.dart';
import '../theme.dart';
import '../widgets/app_toast.dart';

/// Contractor plan, monthly job quota, plans and add-on packs.
///
/// Plans and add-ons are paid by card (PayHere). Monthly plans paid by card
/// renew each month until cancelled. The app never activates a plan itself:
/// payment-engine does once PayHere notifies it, and the
/// push notification that follows refreshes this screen.
class SubscriptionScreen extends StatefulWidget {
  /// Defaults to the signed-in contractor.
  final String? contractorId;

  const SubscriptionScreen({super.key, this.contractorId});

  static Future<void> open(BuildContext context, {String? contractorId}) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        settings: const RouteSettings(name: routeName),
        builder: (_) => SubscriptionScreen(contractorId: contractorId),
      ),
    );
  }

  static const routeName = '/subscription';

  /// The PayHere SDK payment object from the backend checkout. The hash is
  /// for the web checkout only, and the SDK wants a double amount.
  static Map<String, dynamic> payHerePaymentObject(
    Map<String, dynamic> checkout,
  ) {
    final payment = Map<String, dynamic>.from(checkout)..remove('hash');
    final amount = payment['amount'];
    payment['amount'] = amount is num
        ? amount.toDouble()
        : double.tryParse('$amount') ?? 0;
    payment['sandbox'] = payment['sandbox'] == true;
    payment.removeWhere((_, value) => value == null);
    return payment;
  }

  @override
  State<SubscriptionScreen> createState() => _SubscriptionScreenState();
}

class _SubscriptionScreenState extends State<SubscriptionScreen> {
  final SubscriptionStore _store = SubscriptionStore.instance;

  List<Plan> _plans = const [];
  List<Plan> _addons = const [];
  bool _loading = true;
  Object? _loadError;

  /// Plan code whose card payment is loading.
  String? _busyPlanCode;
  bool _cancellingAutoRenew = false;

  String? get _contractorId =>
      widget.contractorId ?? PreferencesService().getContractorId();
  String? get _accountId => PreferencesService().getContractorAccountId();

  AppLocalizations get _loc => AppLocalizations.of(
    Provider.of<LanguageProvider>(context, listen: false).locale,
  );

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _store.subscription.value == null;
      _loadError = null;
    });
    try {
      final results = await Future.wait([
        _store.loadPlans(PlanKind.subscription),
        _store.loadPlans(PlanKind.addon),
        _store.refresh(contractorId: _contractorId),
      ]);
      if (!mounted) return;
      setState(() {
        _plans = List<Plan>.from(results[0] as List<Plan>)
          ..sort((a, b) => a.price.compareTo(b.price));
        _addons = List<Plan>.from(results[1] as List<Plan>)
          ..sort((a, b) => a.jobLimit.compareTo(b.jobLimit));
        if (results[2] == null && _store.subscription.value == null) {
          _loadError = _loc.couldNotLoadSubscription;
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _loadError = error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _formatDate(DateTime? date) {
    if (date == null) return '-';
    return DateFormat('d MMM yyyy').format(date.toLocal());
  }

  String _formatPrice(double price, String currency) {
    final amount = NumberFormat('#,##0.##').format(price);
    return currency.isEmpty ? amount : '$currency $amount';
  }

  // ---------------------------------------------------------------------------
  // Payment method
  // ---------------------------------------------------------------------------

  /// Confirms the card payment. Card (PayHere) is the only payment method.
  Future<void> _pay(Plan plan, Subscription subscription) async {
    if (_busyPlanCode != null) return;
    final loc = _loc;
    if (!subscription.cardPayments) {
      AppToast.info(loc.onlinePaymentsUnavailable);
      return;
    }
    final method = await showModalBottomSheet<_PayMethod>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _buildPayMethodSheet(ctx, loc, plan),
    );
    if (!mounted) return;
    if (method == _PayMethod.card) await _payByCard(plan);
  }

  Widget _buildPayMethodSheet(
    BuildContext ctx,
    AppLocalizations loc,
    Plan plan,
  ) {
    Widget option(
      _PayMethod method,
      IconData icon,
      String title,
      String subtitle,
    ) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Material(
          color: AppColors.gray0,
          borderRadius: BorderRadius.circular(12),
          child: ListTile(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            leading: Icon(icon, color: AppColors.orange),
            title: Text(
              title,
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                color: AppColors.text,
              ),
            ),
            subtitle: Text(
              subtitle,
              style: const TextStyle(fontSize: 12, color: AppColors.text2),
            ),
            trailing: const Icon(Icons.chevron_right, color: AppColors.text3),
            onTap: () => Navigator.pop(ctx, method),
          ),
        ),
      );
    }

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.gray2,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              loc.choosePaymentMethod,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: AppColors.text,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${plan.name} · ${_formatPrice(plan.price, plan.currency)}',
              style: const TextStyle(fontSize: 13, color: AppColors.text2),
            ),
            const SizedBox(height: 16),
            option(
              _PayMethod.card,
              Icons.credit_card,
              loc.payByCard,
              plan.isAddon ? loc.payByCardOnceHint : loc.payByCardRecurringHint,
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Card (PayHere)
  // ---------------------------------------------------------------------------

  Future<void> _payByCard(Plan plan) async {
    final contractorId = _contractorId;
    if (contractorId == null || _busyPlanCode != null) return;
    final loc = _loc;
    setState(() => _busyPlanCode = plan.code);

    final _CardResult result;
    try {
      final checkout = await ApiService().startPayHereCheckout(
        contractorId: contractorId,
        planCode: plan.code,
        accountId: _accountId,
      );
      final completer = Completer<_CardResult>();
      PayHere.startPayment(
        SubscriptionScreen.payHerePaymentObject(checkout),
        (_) => completer.complete(const _CardResult(_CardOutcome.completed)),
        (error) => completer.complete(_CardResult(_CardOutcome.failed, error)),
        () => completer.complete(const _CardResult(_CardOutcome.dismissed)),
      );
      result = await completer.future;
    } catch (error) {
      if (mounted) {
        AppToast.fromError(error, loc: loc, fallback: loc.cardPaymentFailed);
      }
      return;
    } finally {
      if (mounted) setState(() => _busyPlanCode = null);
    }
    if (!mounted) return;

    switch (result.outcome) {
      case _CardOutcome.completed:
        AppToast.info(loc.cardPaymentProcessing);
        await _waitForPlanUpdate();
      case _CardOutcome.dismissed:
        AppToast.info(loc.cardPaymentCancelled);
      case _CardOutcome.failed:
        debugPrint('PayHere payment failed: ${result.message}');
        AppToast.error(loc.cardPaymentFailed);
    }
  }

  /// PayHere tells payment-engine about the payment a moment after the SDK
  /// returns, so reload a few times until the subscription changes.
  Future<void> _waitForPlanUpdate() async {
    String snapshot(Subscription? s) => jsonEncode(s?.toJson());
    final before = snapshot(_store.subscription.value);
    for (var attempt = 0; attempt < 6; attempt++) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted) return;
      final now = await _store.refresh(contractorId: _contractorId);
      if (now != null && snapshot(now) != before) return;
    }
    if (mounted) AppToast.info(_loc.cardPaymentPending);
  }

  Future<void> _confirmCancelAutoRenew(Subscription subscription) async {
    final contractorId = _contractorId;
    if (contractorId == null || _cancellingAutoRenew) return;
    final loc = _loc;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(loc.cancelAutoRenewTitle),
        content: Text(
          loc.cancelAutoRenewMessage(
            _formatDate(subscription.currentPeriodEnd),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(loc.keepAutoRenew),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.red),
            child: Text(loc.cancelAutoRenew),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _cancellingAutoRenew = true);
    try {
      final updated = await ApiService().cancelAutoRenew(
        contractorId: contractorId,
        accountId: _accountId,
      );
      _store.subscription.value = updated;
      AppToast.success(loc.autoRenewCancelled);
    } catch (error) {
      if (mounted) AppToast.fromError(error, loc: loc);
    } finally {
      if (mounted) setState(() => _cancellingAutoRenew = false);
    }
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context.watch<LanguageProvider>().locale);
    return Scaffold(
      backgroundColor: AppColors.gray0,
      body: Stack(
        children: [
          ValueListenableBuilder<Subscription?>(
            valueListenable: _store.subscription,
            builder: (context, subscription, _) => RefreshIndicator(
              onRefresh: _load,
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(child: _buildHeader(loc)),
                  SliverPadding(
                    padding: const EdgeInsets.all(20),
                    sliver: SliverList.list(
                      children: _buildBody(loc, subscription),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildBody(AppLocalizations loc, Subscription? subscription) {
    if (_loading && subscription == null) {
      return const [
        Padding(
          padding: EdgeInsets.only(top: 48),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    if (subscription == null) {
      return [_buildError(loc)];
    }

    return [
      if (_store.usingSampleData) ...[
        _buildNotice(
          loc.sampleDataNotice,
          icon: Icons.cloud_off_outlined,
          color: AppColors.warning,
          background: AppColors.warningPale,
        ),
        const SizedBox(height: 12),
      ],
      _buildUsageCard(loc, subscription),
      const SizedBox(height: 24),
      _buildSectionTitle(loc.choosePlan),
      const SizedBox(height: 12),
      for (final plan in _plans) ...[
        _buildPlanCard(loc, plan, subscription),
        const SizedBox(height: 12),
      ],
      if (_addons.isNotEmpty) ...[
        const SizedBox(height: 12),
        _buildSectionTitle(loc.extraJobs, subtitle: loc.extraJobsSubtitle),
        const SizedBox(height: 12),
        for (final addon in _addons) ...[
          _buildAddonCard(loc, addon, subscription),
          const SizedBox(height: 12),
        ],
      ],
      const SizedBox(height: 24),
    ];
  }

  Widget _buildHeader(AppLocalizations loc) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: AppColors.contractorGradient,
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 20, 20),
          child: Row(
            children: [
              IconButton(
                onPressed: () => Navigator.maybePop(context),
                icon: const Icon(Icons.arrow_back, color: Colors.white),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      loc.subscription,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      loc.subscriptionSubtitle,
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.white.withValues(alpha: 0.85),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildError(AppLocalizations loc) {
    final message = _loadError is String
        ? _loadError as String
        : AppToast.describeError(
            _loadError ?? loc.couldNotLoadSubscription,
            fallback: loc.couldNotLoadSubscription,
          );
    return Padding(
      padding: const EdgeInsets.only(top: 48),
      child: Column(
        children: [
          const Icon(Icons.error_outline, size: 48, color: AppColors.red),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.text2),
          ),
          const SizedBox(height: 12),
          ElevatedButton(onPressed: _load, child: Text(loc.retry)),
        ],
      ),
    );
  }

  BoxDecoration get _cardDecoration => BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.circular(16),
    boxShadow: [
      BoxShadow(
        color: Colors.black.withValues(alpha: 0.06),
        blurRadius: 12,
        offset: const Offset(0, 2),
      ),
    ],
  );

  Widget _buildSectionTitle(String title, {String? subtitle}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: AppColors.text,
          ),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: const TextStyle(fontSize: 12, color: AppColors.text3),
          ),
        ],
      ],
    );
  }

  Widget _buildNotice(
    String text, {
    required IconData icon,
    required Color color,
    required Color background,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 13, color: color)),
          ),
        ],
      ),
    );
  }

  Color _statusColor(String status) {
    switch (status.toUpperCase()) {
      case SubscriptionStatus.active:
        return AppColors.green;
      default:
        return AppColors.red;
    }
  }

  String _planName(String code) {
    for (final plan in _plans) {
      if (plan.code == code) return plan.name;
    }
    return code;
  }

  Widget _buildUsageCard(AppLocalizations loc, Subscription subscription) {
    final total = subscription.totalJobs;
    final used = subscription.usedJobs;
    final progress = total == 0 ? 1.0 : used / total;
    final statusColor = _statusColor(subscription.status);
    final barColor = subscription.remainingJobs == 0
        ? AppColors.red
        : subscription.remainingJobs <= 1
        ? AppColors.warning
        : AppColors.green;

    return Container(
      decoration: _cardDecoration,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.orangePale,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.workspace_premium_outlined,
                  color: AppColors.orange,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  _planName(subscription.plan.code),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: AppColors.text,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  loc.subscriptionStatusLabel(subscription.status),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: statusColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Text(
            loc.jobsUsed(used, total),
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: AppColors.text,
            ),
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: progress.clamp(0.0, 1.0),
              minHeight: 8,
              backgroundColor: AppColors.gray2,
              color: barColor,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  loc.jobsRemaining(subscription.remainingJobs),
                  style: const TextStyle(fontSize: 12, color: AppColors.text2),
                ),
              ),
              if (subscription.isFree)
                Text(
                  loc.resetsOn(_formatDate(subscription.currentPeriodEnd)),
                  style: const TextStyle(fontSize: 12, color: AppColors.text2),
                ),
            ],
          ),
          for (final addon in subscription.addons) ...[
            const SizedBox(height: 4),
            Text(
              loc.addonJobsUntil(
                addon.remainingJobs,
                addon.plan.jobLimit,
                _formatDate(addon.periodEnd),
              ),
              style: const TextStyle(fontSize: 12, color: AppColors.text3),
            ),
          ],
          if (subscription.prepaidPeriods > 0) ...[
            const SizedBox(height: 12),
            _buildNotice(
              loc.prepaidMonths(subscription.prepaidPeriods),
              icon: Icons.check_circle_outline,
              color: AppColors.green,
              background: AppColors.greenPale,
            ),
          ],
          if (subscription.autoRenew != null) ...[
            const SizedBox(height: 12),
            _buildNotice(
              subscription.autoRenew!.upcomingDate() != null
                  ? loc.renewsOn(
                      _formatDate(subscription.autoRenew!.upcomingDate()),
                    )
                  : loc.renewsMonthly,
              icon: Icons.autorenew,
              color: AppColors.green,
              background: AppColors.greenPale,
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _cancellingAutoRenew
                    ? null
                    : () => _confirmCancelAutoRenew(subscription),
                style: TextButton.styleFrom(foregroundColor: AppColors.red),
                child: _cancellingAutoRenew
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(loc.cancelAutoRenew),
              ),
            ),
          ],
          if (!subscription.isFree &&
              subscription.prepaidPeriods == 0 &&
              subscription.autoRenew == null) ...[
            const SizedBox(height: 12),
            _buildNotice(
              loc.planEndsOn(_formatDate(subscription.currentPeriodEnd)),
              icon: Icons.event_busy_outlined,
              color: AppColors.warning,
              background: AppColors.warningPale,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPlanCard(
    AppLocalizations loc,
    Plan plan,
    Subscription subscription,
  ) {
    final isCurrent = plan.code == subscription.plan.code;
    final busy = _busyPlanCode == plan.code;
    final String? actionLabel;
    final renewing = subscription.autoRenew?.planCode == plan.code;
    if (plan.isFree || renewing) {
      // a plan renewing by card is charged automatically each month
      actionLabel = null;
    } else if (isCurrent) {
      // paying for the current plan again pays for the next month
      actionLabel = loc.payNextMonth;
    } else if (subscription.isFree) {
      actionLabel = loc.subscribe;
    } else if (plan.price > subscription.plan.price) {
      actionLabel = loc.upgrade;
    } else {
      actionLabel = loc.switchPlan;
    }

    return Container(
      decoration: _cardDecoration.copyWith(
        border: isCurrent
            ? Border.all(color: AppColors.orange, width: 1.5)
            : null,
      ),
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  runSpacing: 4,
                  children: [
                    Text(
                      plan.name,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppColors.text,
                      ),
                    ),
                    if (isCurrent) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.orangePale,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          loc.currentPlan,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppColors.orange,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  loc.jobsPerMonth(plan.jobLimit),
                  style: const TextStyle(fontSize: 13, color: AppColors.text2),
                ),
                const SizedBox(height: 6),
                Text(
                  plan.isFree
                      ? loc.free
                      : '${_formatPrice(plan.price, plan.currency)} ${loc.perMonth}',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.text,
                  ),
                ),
              ],
            ),
          ),
          if (actionLabel != null)
            ElevatedButton(
              onPressed: _busyPlanCode == null
                  ? () => _pay(plan, subscription)
                  : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.orange,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Text(actionLabel),
            ),
        ],
      ),
    );
  }

  Widget _buildAddonCard(
    AppLocalizations loc,
    Plan addon,
    Subscription subscription,
  ) {
    final busy = _busyPlanCode == addon.code;
    return Container(
      decoration: _cardDecoration,
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppColors.bluePale,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.add_box_outlined,
              color: AppColors.blue,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  addon.name,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: AppColors.text,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _formatPrice(addon.price, addon.currency),
                  style: const TextStyle(fontSize: 13, color: AppColors.text2),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          // Flexible so a long label ("Buy 15 more jobs", or Sinhala) wraps instead of
          // squeezing the pack name on narrow phones
          Flexible(
            child: OutlinedButton(
              onPressed: _busyPlanCode == null
                  ? () => _pay(addon, subscription)
                  : null,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.blue,
                side: const BorderSide(color: AppColors.blue),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(
                      loc.buyMoreJobs(addon.jobLimit),
                      textAlign: TextAlign.center,
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

enum _PayMethod { card }

enum _CardOutcome { completed, failed, dismissed }

class _CardResult {
  final _CardOutcome outcome;
  final String? message;

  const _CardResult(this.outcome, [this.message]);
}
