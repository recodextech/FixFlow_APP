import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../models/subscription.dart';
import '../providers/language_provider.dart';
import '../screens/subscription_screen.dart';
import '../services/subscription_store.dart';
import '../theme.dart';

/// Why the contractor is asked to look at plans.
enum SubscriptionPromptKind {
  /// No job left on any plan or add-on pack.
  limitReached,

  /// On the FREE plan with jobs still left.
  freePlan,
}

/// Which prompt [subscription] needs, or null when the contractor is on a
/// paid plan with jobs left (or the subscription isn't loaded yet).
SubscriptionPromptKind? subscriptionPromptFor(Subscription? subscription) {
  if (subscription == null) return null;
  if (subscription.remainingJobs <= 0) {
    return SubscriptionPromptKind.limitReached;
  }
  if (subscription.plan.code.toUpperCase() == freePlanCode) {
    return SubscriptionPromptKind.freePlan;
  }
  return null;
}

const freePlanCode = 'FREE';

/// A card at the top of the contractor dashboard that opens the subscription
/// screen when the job limit is reached, or invites FREE contractors to get
/// more jobs. Hidden otherwise. Follows [SubscriptionStore].
class SubscriptionPrompt extends StatelessWidget {
  final String contractorId;

  const SubscriptionPrompt({super.key, required this.contractorId});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Subscription?>(
      valueListenable: SubscriptionStore.instance.subscription,
      builder: (context, subscription, _) {
        final kind = subscriptionPromptFor(subscription);
        if (kind == null) return const SizedBox.shrink();
        final loc = AppLocalizations.of(
          Provider.of<LanguageProvider>(context).locale,
        );
        return _PromptCard(
          kind: kind,
          subscription: subscription!,
          loc: loc,
          onTap: () => _openPlans(context),
        );
      },
    );
  }

  Future<void> _openPlans(BuildContext context) async {
    await SubscriptionScreen.open(context, contractorId: contractorId);
    await SubscriptionStore.instance.refresh(contractorId: contractorId);
  }
}

class _PromptCard extends StatelessWidget {
  final SubscriptionPromptKind kind;
  final Subscription subscription;
  final AppLocalizations loc;
  final VoidCallback onTap;

  const _PromptCard({
    required this.kind,
    required this.subscription,
    required this.loc,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final limitReached = kind == SubscriptionPromptKind.limitReached;
    final accent = limitReached ? AppColors.red : AppColors.blue;
    final title = limitReached ? loc.jobLimitReached : loc.freePlan;
    final message = limitReached
        ? loc.usedAllJobs(subscription.totalJobs)
        : loc.freePlanJobsLeft(subscription.remainingJobs);

    return Container(
      key: const Key('subscription-prompt'),
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(
            limitReached ? Icons.block : Icons.workspace_premium_outlined,
            color: accent,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  message,
                  style: const TextStyle(fontSize: 12, color: AppColors.text2),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          ElevatedButton(
            onPressed: onTap,
            style: ElevatedButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              visualDensity: VisualDensity.compact,
            ),
            child: Text(limitReached ? loc.getMoreJobs : loc.subscribe),
          ),
        ],
      ),
    );
  }
}
