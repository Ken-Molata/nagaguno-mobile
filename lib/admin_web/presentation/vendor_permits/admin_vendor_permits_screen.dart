// lib/admin_web/presentation/vendor_permits/admin_vendor_permits_screen.dart
//
// REVERSED, BY EXPLICIT REQUEST: this used to be the manual review
// queue for routes/vendorPermits.js's business-permit submissions --
// now every submission is decided automatically, immediately, at the
// moment it's sent (see that file's own POST / comment), so this
// screen's real job is AUDIT visibility, not a to-do queue. Defaults to
// showing every submission (status: 'all'), most recent first, with
// its already-decided outcome -- not just the ones still 'pending'
// (which, under the new flow, is normally none at all).
//
// The detail dialog still uses the two-column "Submitted by the user"
// / "On record" layout admin_recovery_detail_dialog.dart established
// for account recovery -- the reference row shown is only ever
// demo_registered_vendor_registry's data (see that table's own
// migration comment), but the admin screen itself doesn't call that
// out in its copy; which rows are real is explained outside the app.
//
// REAL BUG FOUND AND FIXED, history worth keeping: this originally
// matched a reference row by permit_type alone, so "On record" showed
// an unrelated demo business under every submission of that type --
// looking like a verified match when it wasn't one. Fixed to match on
// permit_number (then widened to permit_type + permit_number, then to
// a 4-field identity, now six -- full_name, permit_type, permit_number,
// TIN, date_issued, expiry_date together, the exact fields POST /
// itself now compares to decide approve/reject). Business name and
// business address are shown to the admin for their own eyes but
// deliberately play no part in the match. The Approve/Reject buttons
// below are only shown for the rare row that is somehow still
// 'pending' -- an admin override, not the normal path anymore.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_theme.dart';
import '../../../features/vendor_permits/application/vendor_permits_provider.dart';
import '../../../features/vendor_permits/domain/vendor_permit_models.dart';
import '../widgets/admin_queue_scaffold.dart';
import '../widgets/admin_decision_dialogs.dart';

final _vendorPermitQueueProvider =
    FutureProvider.autoDispose<List<AdminVendorPermitRow>>((ref) =>
        ref.watch(vendorPermitsRepositoryProvider).getAdminQueue(status: 'all'));

class AdminVendorPermitsScreen extends ConsumerWidget {
  const AdminVendorPermitsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queueAsync = ref.watch(_vendorPermitQueueProvider);

    return AdminQueueScaffold<AdminVendorPermitRow>(
      title: 'Business Permits',
      subtitle:
          'Proof of a real registered business, required before a Farmer or '
          'Vendor account can list products. Decided automatically on '
          'submission -- full name, permit type, permit number, TIN, date '
          'issued, and expiry date all have to match a record. Shown here '
          'for audit, not for review.',
      asyncItems: queueAsync,
      onRetry: () => ref.invalidate(_vendorPermitQueueProvider),
      emptyLabel: 'No business permit submissions yet.',
      columns: const ['Submitted by', 'Business Name', 'Permit Type', 'Permit #', 'Status', 'Filed'],
      rowCells: (item) => [
        Text(item.vendorName),
        Text(item.businessName),
        Text(item.permitTypeLabel),
        Text(item.permitNumber),
        Text(item.status,
            style: TextStyle(
                color: item.status == 'approved'
                    ? AppColors.statusSuccessFg
                    : item.status == 'rejected'
                        ? AppColors.error
                        : null,
                fontWeight: FontWeight.bold)),
        Text(_fmt(item.submittedAt)),
      ],
      onOpen: (item) => showDialog(
        context: context,
        builder: (_) => _VendorPermitDetailDialog(
          row: item,
          onDecided: () => ref.invalidate(_vendorPermitQueueProvider),
        ),
      ),
    );
  }

  String _fmt(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

class _VendorPermitDetailDialog extends ConsumerStatefulWidget {
  const _VendorPermitDetailDialog({required this.row, required this.onDecided});
  final AdminVendorPermitRow row;
  final VoidCallback onDecided;

  @override
  ConsumerState<_VendorPermitDetailDialog> createState() =>
      _VendorPermitDetailDialogState();
}

class _VendorPermitDetailDialogState
    extends ConsumerState<_VendorPermitDetailDialog> {
  String? _documentUrl;
  String? _documentError;
  // The single reference row that matches this submission's
  // permit_type, if any exists -- not the whole registry. Computed
  // client-side from the small (handful of rows) registry list;
  // getDemoRegistry() still returns all of them since that's also
  // used elsewhere, but this dialog only ever shows the one relevant
  // to THIS submission.
  DemoRegisteredVendor? _matchingReference;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = ref.read(vendorPermitsRepositoryProvider);
    String? documentUrl;
    String? documentError;
    DemoRegisteredVendor? matchingReference;
    String? error;

    try {
      documentUrl = await repo.getAdminDocumentUrl(widget.row.id);
    } catch (_) {
      documentError = 'Document unavailable.';
    }
    try {
      final registry = await repo.getDemoRegistry();
      // REAL CHANGE, BY EXPLICIT REQUEST: the match moved off
      // (permitType, permitNumber) onto a 4-field identity, now a
      // 6-field one -- full name, permit number, TIN, date issued, and
      // expiry date, plus permit type itself. businessName/
      // businessAddress are shown to the admin for their own eyes but
      // deliberately play no part in the match itself. This mirrors
      // routes/vendorPermits.js POST /'s own match exactly, so what
      // this dialog shows as "On record" is the same row (or lack of
      // one) that already decided this submission automatically --
      // null expiry_date on both sides counts as equal (a document
      // with no printed expiry, e.g. a BIR Form 2303, genuinely has
      // none on either side, not a mismatch).
      final submittedName = widget.row.submittedFullName?.trim().toLowerCase();
      final submittedNumber = widget.row.permitNumber.trim().toLowerCase();
      final submittedTin = widget.row.tin?.trim().toLowerCase();
      for (final v in registry) {
        final vName = v.fullName?.trim().toLowerCase();
        final vTin = v.tin?.trim().toLowerCase();
        if (submittedNumber.isNotEmpty &&
            vName == submittedName &&
            v.permitType == widget.row.permitType &&
            v.permitNumber.trim().toLowerCase() == submittedNumber &&
            vTin == submittedTin &&
            v.dateIssued == widget.row.dateIssued &&
            v.expiryDate == widget.row.expiryDate) {
          matchingReference = v;
          break;
        }
      }
    } catch (_) {
      error = "Couldn't load the on-record reference.";
    }

    if (mounted) {
      setState(() {
        _documentUrl = documentUrl;
        _documentError = documentError;
        _matchingReference = matchingReference;
        _error = error;
        _loading = false;
      });
    }
  }

  // REAL BUG FOUND AND FIXED: this never caught a failed decide() call
  // -- the backend was throwing on every single Approve/Reject (a
  // separate bug, now fixed: notify() inserted a notification_type
  // value that was never added to the enum, so the whole transaction,
  // including the status update, rolled back every time), and with no
  // try/catch here, that error vanished silently: no SnackBar, no
  // dialog staying open with an explanation, nothing -- while the
  // submission quietly stayed pending. Now mirrors the same
  // catch-and-report pattern every other admin decision screen uses
  // (e.g. admin_settlements_screen.dart).
  Future<void> _decide({required bool approve, String? rejectionReason}) async {
    try {
      await runAdminDecision(context, () async {
        await ref.read(vendorPermitsRepositoryProvider).decide(
              widget.row.id,
              approve: approve,
              rejectionReason: rejectionReason,
            );
      });
      if (mounted) {
        // Captured before pop() so it's not read from a context that's
        // about to be torn down -- the ScaffoldMessengerState itself
        // belongs to the underlying screen and stays valid regardless.
        final messenger = ScaffoldMessenger.of(context);
        widget.onDecided();
        Navigator.of(context).pop();
        messenger.showSnackBar(SnackBar(
            content: Text(approve ? 'Submission approved.' : 'Submission rejected.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(adminErrorMessage(e,
                fallback: "Couldn't record that decision. Please try again."))));
      }
    }
  }

  static const _notProvided = 'Not provided (filed before this was required)';

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final ref_ = _matchingReference;
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820, maxHeight: 720),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Expanded(
                          child: Text('Business Permit Submission — ${row.vendorName}',
                              style: AppTypography.h2)),
                      IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.of(context).pop()),
                    ]),
                    const SizedBox(height: AppSpacing.xs),
                    Text('Filed ${_fmt(row.submittedAt)}', style: AppTypography.bodySmall),
                    if (row.isExpired) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
                        decoration: BoxDecoration(
                          color: AppColors.error.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                        ),
                        child: Text(
                          'The expiry date entered by the vendor has already passed.',
                          style: AppTypography.bodySmall.copyWith(color: AppColors.error),
                        ),
                      ),
                    ],
                    const SizedBox(height: AppSpacing.md),
                    Expanded(
                      child: SingleChildScrollView(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: _ColumnCard(
                                title: 'Submitted by the user',
                                fields: {
                                  'Full name': row.submittedFullName ?? _notProvided,
                                  'Business name': row.businessName,
                                  'Permit type': row.permitTypeLabel,
                                  'Permit number': row.permitNumber,
                                  'TIN': row.tin ?? _notProvided,
                                  'Business address': row.businessAddress ?? _notProvided,
                                  'Issuing office': row.issuingAuthority ?? _notProvided,
                                  'Date issued': row.dateIssued == null
                                      ? _notProvided
                                      : _fmt(row.dateIssued!),
                                  'Expiry date': row.expiryDate == null
                                      ? 'Not shown on document'
                                      : _fmt(row.expiryDate!),
                                },
                                imageUrl: _documentUrl,
                                imageError: _documentError,
                              ),
                            ),
                            const SizedBox(width: AppSpacing.md),
                            Expanded(
                              child: ref_ == null
                                  ? Container(
                                      padding: const EdgeInsets.all(AppSpacing.md),
                                      decoration: BoxDecoration(
                                        color: AppColors.backgroundStart,
                                        borderRadius: BorderRadius.circular(AppRadius.md),
                                      ),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('On record', style: AppTypography.h3),
                                          const SizedBox(height: AppSpacing.sm),
                                          Text(
                                            'No matching on-record reference found for permit number "${row.permitNumber}" '
                                            '(matched on full name, permit type, permit number, TIN, date issued, and expiry date together).',
                                            style: AppTypography.bodySmall,
                                          ),
                                        ],
                                      ),
                                    )
                                  : _ColumnCard(
                                      title: 'On record',
                                      fields: {
                                        'Full name': ref_.fullName ?? '—',
                                        'Business name': ref_.businessName,
                                        'Permit type': row.permitTypeLabel,
                                        'Permit number': ref_.permitNumber,
                                        'TIN': ref_.tin ?? '—',
                                        'Business address': ref_.businessAddress ?? '—',
                                        'Date issued': ref_.dateIssued == null
                                            ? '—'
                                            : _fmt(ref_.dateIssued!),
                                        'Expiry date': ref_.expiryDate == null
                                            ? 'Not shown on document'
                                            : _fmt(ref_.expiryDate!),
                                      },
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: AppSpacing.sm),
                      Text(_error!, style: const TextStyle(color: AppColors.error)),
                    ],
                    const SizedBox(height: AppSpacing.md),
                    // BY EXPLICIT REQUEST: the admin's real backstop for
                    // an automatic decision -- the document photo
                    // (loaded above) is exactly what they'd be looking
                    // at to decide this is warranted. 'pending' is kept
                    // only as a rare-edge-case path (nothing in the
                    // normal flow leaves a row pending anymore); the
                    // real everyday actions are revoking an approval or
                    // overriding an automatic rejection.
                    if (row.status == 'pending')
                      Row(children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () async {
                              final note = await showNoteDialog(
                                context: context,
                                title: 'Reject Submission',
                                label: 'Reason shown to the vendor',
                              );
                              if (note != null) {
                                await _decide(approve: false, rejectionReason: note);
                              }
                            },
                            style: OutlinedButton.styleFrom(foregroundColor: AppColors.error),
                            child: const Text('Reject'),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: ElevatedButton(
                            onPressed: () => _decide(approve: true),
                            child: const Text('Approve (override)'),
                          ),
                        ),
                      ])
                    else ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(AppSpacing.sm),
                        decoration: BoxDecoration(
                          color: row.status == 'approved'
                              ? AppColors.statusSuccessFg.withValues(alpha: 0.1)
                              : AppColors.error.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                        ),
                        child: Text(
                          row.status == 'approved'
                              ? 'Decided automatically: approved.'
                              : 'Decided automatically: rejected. ${row.rejectionReason ?? ''}',
                          style: AppTypography.bodySmall,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      if (row.status == 'approved')
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton(
                            onPressed: () async {
                              final note = await showNoteDialog(
                                context: context,
                                title: 'Revoke Approval',
                                label: 'Reason shown to the vendor',
                              );
                              if (note != null) {
                                await _decide(approve: false, rejectionReason: note);
                              }
                            },
                            style: OutlinedButton.styleFrom(foregroundColor: AppColors.error),
                            child: const Text('Revoke Approval'),
                          ),
                        )
                      else
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            onPressed: () => _decide(approve: true),
                            child: const Text('Approve Anyway (override)'),
                          ),
                        ),
                    ],
                  ],
                ),
        ),
      ),
    );
  }

  String _fmt(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

/// Same visual shape as account_recovery's own private _ColumnCard --
/// duplicated locally rather than exported/shared across two unrelated
/// admin screens for a single small widget.
class _ColumnCard extends StatelessWidget {
  const _ColumnCard({
    required this.title,
    required this.fields,
    this.imageUrl,
    this.imageError,
  });

  final String title;
  final Map<String, String> fields;
  final String? imageUrl;
  final String? imageError;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: AppTypography.h3),
          const SizedBox(height: AppSpacing.sm),
          for (final entry in fields.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                      width: 120,
                      child: Text(entry.key, style: AppTypography.bodySmall)),
                  Expanded(child: Text(entry.value, style: AppTypography.body)),
                ],
              ),
            ),
          if (imageUrl != null) ...[
            const SizedBox(height: AppSpacing.sm),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: Image.network(imageUrl!,
                  height: 180, width: double.infinity, fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Text(
                      'Document could not be displayed (it may be a PDF — open the link directly).')),
            ),
          ] else if (imageError != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(imageError!,
                style: AppTypography.bodySmall.copyWith(color: AppColors.error)),
          ],
        ],
      ),
    );
  }
}
