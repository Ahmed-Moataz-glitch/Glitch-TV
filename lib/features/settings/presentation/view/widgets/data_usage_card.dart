import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:glitch_tv/core/services/data_usage_service.dart';
import 'package:glitch_tv/core/utils/app_colors.dart';
import 'package:glitch_tv/core/utils/app_theme.dart';

class DataUsageCard extends StatefulWidget {
  const DataUsageCard({super.key});

  @override
  State<DataUsageCard> createState() => _DataUsageCardState();
}

class _DataUsageCardState extends State<DataUsageCard> {
  final DataUsageService _service = DataUsageService.instance;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _service.addListener(_onUsageUpdated);
    unawaited(_service.refresh());
    _pollTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (mounted) {
        unawaited(_service.refresh());
      }
    });
  }

  void _onUsageUpdated() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _service.removeListener(_onUsageUpdated);
    super.dispose();
  }

  Future<void> _confirmReset() async {
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: context.cardBg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20.r),
            side: BorderSide(
              color: context.isDark
                  ? Colors.white.withValues(alpha: 0.1)
                  : Colors.black.withValues(alpha: 0.1),
            ),
          ),
          title: Text(
            l10n?.resetDataUsageTitle ?? 'Reset Data Counter',
            style: TextStyle(
              color: context.textPrimary,
              fontSize: 17.sp,
              fontWeight: FontWeight.bold,
            ),
          ),
          content: Text(
            l10n?.resetDataUsageConfirm ??
                'Are you sure you want to reset the data usage counter to 0 MB?',
            style: TextStyle(
              color: context.textSecondary,
              fontSize: 13.5.sp,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(
                l10n?.cancel ?? 'Cancel',
                style: TextStyle(color: context.textSecondary),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(
                l10n?.resetDataUsage ?? 'Reset',
                style: const TextStyle(
                  color: AppColors.primaryLight,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        );
      },
    );

    if (confirmed == true) {
      await _service.reset();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final snapshot = _service.snapshot;
    final mbUnit = l10n?.mbUnit ?? 'MB';
    final totalFormatted =
        '${DataUsageService.formatMegabytesValue(snapshot.totalBytes)} $mbUnit';
    final sessionFormatted =
        '${DataUsageService.formatMegabytesValue(snapshot.sessionBytes)} $mbUnit';

    return Container(
      padding: EdgeInsets.all(16.r),
      decoration: BoxDecoration(
        color: context.cardBg,
        borderRadius: BorderRadius.circular(16.r),
        border: Border.all(
          color: context.isDark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.black.withValues(alpha: 0.06),
          width: 1.0,
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 42.r,
                height: 42.r,
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12.r),
                ),
                child: Icon(
                  Icons.data_usage_rounded,
                  color: AppColors.primaryLight,
                  size: 22.sp,
                ),
              ),
              SizedBox(width: 14.w),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n?.totalDataUsed ?? 'Total Data Used',
                      style: TextStyle(
                        fontSize: 13.sp,
                        color: context.textSecondary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    SizedBox(height: 2.h),
                    Text(
                      totalFormatted,
                      style: TextStyle(
                        fontSize: 20.sp,
                        fontWeight: FontWeight.bold,
                        color: AppColors.primaryLight,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: () => unawaited(_service.refresh()),
                icon: Icon(
                  Icons.refresh_rounded,
                  color: AppColors.primaryLight,
                  size: 22.sp,
                ),
              ),
            ],
          ),
          SizedBox(height: 10.h),
          Divider(
            color: context.isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.06),
          ),
          SizedBox(height: 6.h),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${l10n?.sessionDataUsed ?? 'Current Session'}: $sessionFormatted',
                  style: TextStyle(
                    fontSize: 12.5.sp,
                    color: context.textSecondary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: _confirmReset,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.primaryLight,
                  padding: EdgeInsets.symmetric(
                    horizontal: 10.w,
                    vertical: 4.h,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: Icon(Icons.restart_alt_rounded, size: 16.sp),
                label: Text(
                  l10n?.resetDataUsage ?? 'Reset',
                  style: TextStyle(
                    fontSize: 12.5.sp,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
