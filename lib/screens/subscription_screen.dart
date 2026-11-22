import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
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
/// Plans and add-ons are paid by bank transfer with the contractor's payment
/// reference. The app only shows where to pay: an admin records the transfer,
/// and the push notification that follows refreshes this screen.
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

  @override
  State<SubscriptionScreen> createState() => _SubscriptionScreenState();
}

class _SubscriptionScreenState extends State<SubscriptionScreen> {
  final SubscriptionStore _store = SubscriptionStore.instance;

  List<Plan> _plans = const [];
  List<Plan> _addons = const [];
  bool _loading = true;
  Object? _loadError;

  /// Plan code whose bank details are loading.
  String? _busyPlanCode;
  BankTransferDetails? _bank;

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
  // Bank transfer
  // ---------------------------------------------------------------------------

  Future<void> _showBankTransfer(Plan plan) async {
    final contractorId = _contractorId;
    if (contractorId == null || _busyPlanCode != null) return;
    final loc = _loc;

    var bank = _bank;
    if (bank == null) {
      setState(() => _busyPlanCode = plan.code);
      try {
        bank = await ApiService().getBankTransferDetails(
          contractorId: contractorId,
          accountId: _accountId,
        );
        _bank = bank;
      } catch (error) {
        if (mounted) {
          AppToast.fromError(
            error,
            loc: loc,
            fallback: loc.bankDetailsUnavailable,
          );
        }
        return;
      } finally {
        if (mounted) setState(() => _busyPlanCode = null);
      }
    }
    if (!mounted) return;
    if (!bank.isConfigured) {
      AppToast.info(loc.bankDetailsUnavailable);
      return;
    }
    final details = bank;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _buildBankSheet(ctx, loc, plan, details),
    );
  }

  void _copy(AppLocalizations loc, String label, String value) {
    Clipboard.setData(ClipboardData(text: value));
    AppToast.success(loc.copiedToClipboard(label));
  }

  Widget _buildBankSheet(
    BuildContext ctx,
    AppLocalizations loc,
    Plan plan,
    BankTransferDetails bank,
  ) {
    final currency = plan.currency.isNotEmpty ? plan.currency : bank.currency;
    final amount = _formatPrice(plan.price, currency);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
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
              loc.payByBankTransfer,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: AppColors.text,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              loc.bankTransferIntro(amount, plan.name),
              style: const TextStyle(fontSize: 13, color: AppColors.text2),
            ),
            const SizedBox(height: 16),
            _buildReferenceBox(loc, bank.reference),
            const SizedBox(height: 16),
            _buildBankRow(
              loc,
              loc.amount,
              amount,
              copyValue: plan.price.toStringAsFixed(2),
            ),
            if (bank.bankName.isNotEmpty)
              _buildBankRow(loc, loc.bankName, bank.bankName),
            if (bank.branch.isNotEmpty)
              _buildBankRow(loc, loc.branch, bank.branch),
            if (bank.accountName.isNotEmpty)
              _buildBankRow(loc, loc.accountName, bank.accountName),
            _buildBankRow(
              loc,
              loc.accountNumber,
              bank.accountNumber,
              copyValue: bank.accountNumber,
            ),
            const SizedBox(height: 16),
            _buildNotice(
              loc.bankTransferActivationNote,
              icon: Icons.info_outline,
              color: AppColors.blue,
              background: AppColors.bluePale,
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.orange,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(loc.done),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReferenceBox(AppLocalizations loc, String reference) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.orangePale,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.orange.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            loc.paymentReference,
            style: const TextStyle(fontSize: 12, color: AppColors.text2),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: SelectableText(
                  reference,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.5,
                    color: AppColors.text,
                  ),
                ),
              ),
              IconButton(
                tooltip: loc.paymentReference,
                onPressed: () => _copy(loc, loc.paymentReference, reference),
                icon: const Icon(Icons.copy, color: AppColors.orange),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            loc.paymentReferenceHint,
            style: const TextStyle(fontSize: 12, color: AppColors.text2),
          ),
        ],
      ),
    );
  }

  Widget _buildBankRow(
    AppLocalizations loc,
    String label,
    String value, {
    String? copyValue,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: const TextStyle(fontSize: 13, color: AppColors.text3),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: AppColors.text,
              ),
            ),
          ),
          if (copyValue != null)
            IconButton(
              tooltip: label,
              visualDensity: VisualDensity.compact,
              onPressed: () => _copy(loc, label, copyValue),
              icon: const Icon(Icons.copy, size: 18, color: AppColors.text3),
            ),
        ],
      ),
    );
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
          _buildAddonCard(loc, addon),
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
          if (subscription.paymentReference.isNotEmpty) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  '${loc.paymentReference}: ',
                  style: const TextStyle(fontSize: 12, color: AppColors.text3),
                ),
                Flexible(
                  child: SelectableText(
                    subscription.paymentReference,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.text,
                    ),
                  ),
                ),
              ],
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
          if (!subscription.isFree && subscription.prepaidPeriods == 0) ...[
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
    if (plan.isFree) {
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
                  ? () => _showBankTransfer(plan)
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

  Widget _buildAddonCard(AppLocalizations loc, Plan addon) {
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
          OutlinedButton(
            onPressed: _busyPlanCode == null
                ? () => _showBankTransfer(addon)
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
                : Text(loc.buyMoreJobs(addon.jobLimit)),
          ),
        ],
      ),
    );
  }
}
