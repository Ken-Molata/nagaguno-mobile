// lib/features/onboarding/presentation/onboarding_flow_screen.dart
//
// Simplified from the original 5-screen spec to 4, deliberately: the
// spec's "Role-Specific" screen (buyer shopping context: household/
// bulk/restaurant, etc.) has no corresponding backend column — only
// selected_categories, price_preference, and recommendation_priority
// actually exist (migration 004, buyer_profiles/farmer_profiles/
// vendor_profiles). Building a screen that collects data with nowhere
// real to persist it would be dishonest UI, not a shortcut worth
// taking. Farmer/vendor skip the discovery-preferences step entirely
// (those two columns only exist on buyer_profiles), going straight
// from categories to completion.

import '../../../core/constants/product_categories.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/networking/api_client.dart';
import '../../../core/localization/app_strings.dart';
import '../../authentication/application/auth_controller.dart';
import '../../vendor_permits/presentation/business_permit_submission_screen.dart';
import '../../kyc/presentation/kyc_screen.dart';
import '../../kyc/application/kyc_status_provider.dart';
import '../../kyc/domain/kyc_models.dart';
import '../data/preferences_repository.dart';
import '../domain/preferences.dart';

final preferencesRepositoryProvider = Provider<PreferencesRepository>(
    (ref) => PreferencesRepository(ref.watch(apiClientProvider)));

class OnboardingFlowScreen extends ConsumerStatefulWidget {
  const OnboardingFlowScreen({super.key});
  @override
  ConsumerState<OnboardingFlowScreen> createState() =>
      _OnboardingFlowScreenState();
}

class _OnboardingFlowScreenState extends ConsumerState<OnboardingFlowScreen> {
  // 0 = welcome, 1 = categories, 2 = discovery (buyer only) / identity
  // verification gate (farmer and vendor), 3 = business permit (farmer
  // and vendor -- now reachable only once step 2 reports KYC approved),
  // 4 = completion.
  //
  // By explicit request: a Farmer or Vendor's journey is now two
  // sequential checks, not two independent ones -- identity (KYC)
  // first, business legitimacy (the permit) second, since the
  // permit's own automatic match (see
  // business_permit_submission_screen.dart) assumes the person behind
  // the account has already been confirmed real. Farmer was added
  // alongside Vendor here (both reuse the exact same registry match
  // and vendor_business_permits table -- see routes/products.js's own
  // requiresApprovedBusinessPermit comment for why no separate
  // "farmer permit" type was introduced instead), closing the earlier
  // asymmetry where a Farmer account faced no document check at all
  // beyond personal KYC while a Vendor had to clear one.
  int _step = 0;
  final Set<String> _selectedCategories = {};
  String? _pricePreference;
  final Set<String> _recommendationPriorities = {};
  bool _submitting = false;

  bool get _isBuyer => ref.read(authControllerProvider).user?.isBuyer ?? false;
  bool get _needsBusinessPermit {
    final user = ref.read(authControllerProvider).user;
    return (user?.isVendor ?? false) || (user?.isFarmer ?? false);
  }

  void _next() {
    if (_step == 1) {
      if (_isBuyer) {
        setState(() => _step = 2);
        return;
      }
      if (_needsBusinessPermit) {
        // Farmer and Vendor accounts both need proof of a real
        // registered business before they can start listing
        // (routes/products.js's own requiresApprovedBusinessPermit
        // comment has the full reasoning). Routed through the identity
        // gate first (step 2), not straight to the permit step -- see
        // _buildIdentityGate.
        setState(() => _step = 2);
        return;
      }
      _submitAndFinish(); // buyer-only discovery path already handled above
      return;
    }
    setState(() => _step++);
  }

  Future<void> _submitAndFinish() async {
    setState(() => _submitting = true);
    try {
      await ref.read(preferencesRepositoryProvider).submitPreferences(
            selectedCategories: _selectedCategories.toList(),
            pricePreference: _pricePreference,
            recommendationPriorities: _recommendationPriorities.toList(),
          );
      setState(() => _step = 4);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                ref.read(appStringsProvider).couldntSavePreferences)));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(appStringsProvider);
    return Scaffold(
      backgroundColor: AppColors.backgroundStart,
      body: SafeArea(
        child: switch (_step) {
          0 => _buildWelcome(s),
          1 => _buildCategorySelection(s),
          2 => _needsBusinessPermit ? _buildIdentityGate(s) : _buildDiscoveryPreferences(s),
          // Reached only once _buildIdentityGate has confirmed KYC is
          // approved (it advances _step itself) -- the permit's own
          // automatic match is immediate from here, approved or
          // rejected on submission, never "pending" (see
          // business_permit_submission_screen.dart).
          3 => BusinessPermitSubmissionScreen(
              onDone: _submitAndFinish, allowSkip: false),
          _ => _buildCompletion(s),
        },
      ),
    );
  }

  Widget _buildWelcome(AppStrings s) {
    final name =
        ref.read(authControllerProvider).user?.fullName.split(' ').first ?? '';
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(s.welcomeToNagaGuno(name),
              textAlign: TextAlign.center,
              style: AppTypography.display.copyWith(fontSize: 28)),
          const SizedBox(height: AppSpacing.sm),
          Text(
            s.chooseInterestsIntro,
            textAlign: TextAlign.center,
            style: AppTypography.body,
          ),
          const SizedBox(height: AppSpacing.xl),
          ElevatedButton(onPressed: _next, child: Text(s.getStarted)),
          const SizedBox(height: AppSpacing.sm),
          TextButton(
            onPressed: () => context.go('/home'),
            child: Text(s.setUpLater),
          ),
        ],
      ),
    );
  }

  Widget _buildCategorySelection(AppStrings s) {
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(s.whatAreYouInterestedIn, style: AppTypography.h1),
          const SizedBox(height: AppSpacing.xs),
          Text(s.chooseOneOrMore, style: AppTypography.bodySmall),
          const SizedBox(height: AppSpacing.lg),
          Expanded(
            child: GridView.count(
              crossAxisCount: 2,
              mainAxisSpacing: AppSpacing.sm,
              crossAxisSpacing: AppSpacing.sm,
              childAspectRatio: 1.6,
              children: productCategories.map((cat) {
                final selected = _selectedCategories.contains(cat);
                return _CategoryCard(
                  label: cat,
                  selected: selected,
                  onTap: () => setState(() => selected
                      ? _selectedCategories.remove(cat)
                      : _selectedCategories.add(cat)),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          ElevatedButton(
            onPressed: _selectedCategories.isEmpty ? null : _next,
            child: Text(s.continueLabel),
          ),
        ],
      ),
    );
  }

  Widget _buildDiscoveryPreferences(AppStrings s) {
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(s.aCoupleMoreThings, style: AppTypography.h1),
          const SizedBox(height: AppSpacing.xs),
          Text(s.thisStepIsOptional, style: AppTypography.bodySmall),
          const SizedBox(height: AppSpacing.lg),
          Text(s.pricePreference, style: AppTypography.label),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.xs,
            children: pricePreferenceOptions
                .map((p) => ChoiceChip(
                      label: Text(p),
                      selected: _pricePreference == p,
                      onSelected: (_) => setState(() => _pricePreference = p),
                    ))
                .toList(),
          ),
          const SizedBox(height: AppSpacing.md),
          // UW 21.4: "Shopping preferences: Proximity, Freshness,
          // Affordability. All optional; the user may clear every
          // one." A multi-select (FilterChip, not ChoiceChip) --
          // these three are independent toggles, not a single choice.
          Text(s.whatMattersMostToYou, style: AppTypography.label),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.xs,
            children: shoppingPreferenceOptions.entries
                .map((e) => FilterChip(
                      label: Text(e.value),
                      selected: _recommendationPriorities.contains(e.key),
                      onSelected: (selected) => setState(() => selected
                          ? _recommendationPriorities.add(e.key)
                          : _recommendationPriorities.remove(e.key)),
                    ))
                .toList(),
          ),
          const Spacer(),
          ElevatedButton(
            onPressed: _submitting ? null : _submitAndFinish,
            child: _submitting
                ? const SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: AppColors.accent))
                : Text(s.continueLabel),
          ),
        ],
      ),
    );
  }

  // Step 2 for a Vendor: blocks the business permit step until KYC is
  // actually approved, not merely submitted -- the permit step's own
  // automatic match (business_permit_submission_screen.dart) assumes
  // the account already belongs to a confirmed real person, so the
  // order matters, not just that both eventually happen.
  Widget _buildIdentityGate(AppStrings s) {
    final isVerified = ref.watch(isVerifiedProvider);
    if (isVerified) {
      // Already verified (e.g. re-entering onboarding after KYC was
      // approved mid-session, or a returning user) -- nothing to show,
      // advance straight through.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _step == 2) setState(() => _step = 3);
      });
      return const Center(child: CircularProgressIndicator());
    }
    final kycAsync = ref.watch(kycStatusProvider);
    return kycAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, __) => _buildIdentityGateStart(s, null),
      data: (status) => status.status == KycStatus.pending
          ? _buildIdentityGatePending(s)
          : _buildIdentityGateStart(s, status),
    );
  }

  Future<void> _openKycThenRecheck() async {
    await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const KycScreen()));
    if (!mounted) return;
    // The push may have just gotten a submission in (or, for a Route A
    // Didit flow that already finished, an approval) -- re-read both
    // the detailed status and the account's own isVerified flag rather
    // than trusting whatever either provider cached before the push.
    ref.invalidate(kycStatusProvider);
    await ref.read(authControllerProvider.notifier).refreshUser();
  }

  Widget _buildIdentityGateStart(AppStrings s, KycSubmissionStatus? status) {
    final isRejected = status?.status == KycStatus.rejected ||
        status?.status == KycStatus.resubmissionRequired;
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Icon(Icons.badge_outlined,
              size: 56, color: AppColors.primary),
          const SizedBox(height: AppSpacing.md),
          Text(
              isRejected
                  ? 'Identity verification needs another look'
                  : 'First, let\'s verify it\'s really you',
              style: AppTypography.h1,
              textAlign: TextAlign.center),
          const SizedBox(height: AppSpacing.xs),
          Text(
              isRejected
                  ? (status?.rejectionReason ??
                      'Your previous submission wasn\'t approved. Please resubmit.')
                  : 'Selling as a Vendor starts with confirming your identity. Your business permit step comes right after this is approved.',
              textAlign: TextAlign.center,
              style: AppTypography.body),
          const SizedBox(height: AppSpacing.xl),
          ElevatedButton(
              onPressed: _openKycThenRecheck,
              child: Text(isRejected ? 'Resubmit identity verification' : 'Verify my identity')),
          const SizedBox(height: AppSpacing.sm),
          TextButton(
            onPressed: () => context.go('/home'),
            child: Text(s.setUpLater),
          ),
        ],
      ),
    );
  }

  Widget _buildIdentityGatePending(AppStrings s) {
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Icon(Icons.hourglass_top_outlined,
              size: 56, color: AppColors.primary),
          const SizedBox(height: AppSpacing.md),
          const Text('Your identity verification is under review',
              style: AppTypography.h1, textAlign: TextAlign.center),
          const SizedBox(height: AppSpacing.xs),
          const Text(
              'This can take a moment. Once it\'s approved, come back here to finish submitting your business permit -- you can pick up right where you left off.',
              textAlign: TextAlign.center,
              style: AppTypography.body),
          const SizedBox(height: AppSpacing.xl),
          OutlinedButton(
            onPressed: () async {
              ref.invalidate(kycStatusProvider);
              await ref.read(authControllerProvider.notifier).refreshUser();
            },
            child: const Text('Check again'),
          ),
          const SizedBox(height: AppSpacing.sm),
          TextButton(
            onPressed: () => context.go('/home'),
            child: Text(s.setUpLater),
          ),
        ],
      ),
    );
  }

  Widget _buildCompletion(AppStrings s) {
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.check_circle,
              size: 64, color: AppColors.statusSuccessFg),
          const SizedBox(height: AppSpacing.md),
          Text(s.yourNagaGunoIsReady,
              style: AppTypography.h1, textAlign: TextAlign.center),
          const SizedBox(height: AppSpacing.sm),
          Text(
            s.onboardingCompletionBody,
            textAlign: TextAlign.center,
            style: AppTypography.body,
          ),
          const SizedBox(height: AppSpacing.xl),
          ElevatedButton(
              onPressed: () => context.go('/home'),
              child: Text(s.exploreNagaGuno)),
        ],
      ),
    );
  }
}

class _CategoryCard extends StatelessWidget {
  const _CategoryCard(
      {required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: Container(
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : AppColors.surface,
          border: Border.all(
              color: selected ? AppColors.primary : AppColors.border,
              width: selected ? 2 : 1),
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        child: Center(
          child: Text(
            label,
            style: AppTypography.body.copyWith(
                color: selected ? Colors.white : AppColors.textPrimary,
                fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }
}
