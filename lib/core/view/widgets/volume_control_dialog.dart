import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:glitch_tv/core/utils/app_colors.dart';
import 'package:glitch_tv/core/utils/app_theme.dart';

/// Displays a modal dialog allowing the user to adjust playback volume
/// with a continuous slider and quick-preset percentage chips.
Future<void> showVolumeControlDialog({
  required BuildContext context,
  required double initialVolume,
  required ValueChanged<double> onVolumeChanged,
}) {
  return showDialog<void>(
    context: context,
    useRootNavigator: true,
    builder: (dialogContext) => _VolumeControlDialog(
      initialVolume: initialVolume.clamp(0.0, 1.0),
      onVolumeChanged: onVolumeChanged,
    ),
  );
}

class _VolumeControlDialog extends StatefulWidget {
  final double initialVolume;
  final ValueChanged<double> onVolumeChanged;

  const _VolumeControlDialog({
    required this.initialVolume,
    required this.onVolumeChanged,
  });

  @override
  State<_VolumeControlDialog> createState() => _VolumeControlDialogState();
}

class _VolumeControlDialogState extends State<_VolumeControlDialog> {
  static const List<double> _presets = [0.0, 0.25, 0.5, 0.75, 1.0];
  late double _currentVolume;

  @override
  void initState() {
    super.initState();
    _currentVolume = widget.initialVolume;
  }

  void _updateVolume(double value) {
    final clamped = value.clamp(0.0, 1.0);
    setState(() {
      _currentVolume = clamped;
    });
    widget.onVolumeChanged(clamped);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;

    return AlertDialog(
      scrollable: true,
      backgroundColor: context.cardBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20.r),
        side: BorderSide(
          color: context.isDark
              ? Colors.white.withValues(alpha: 0.1)
              : Colors.black.withValues(alpha: 0.1),
        ),
      ),
      title: Row(
        children: [
          Icon(
            _currentVolume == 0.0
                ? Icons.volume_off_rounded
                : Icons.volume_up_rounded,
            color: AppColors.primaryLight,
            size: 24.sp,
          ),
          SizedBox(width: 8.w),
          Flexible(
            child: Text(
              l10n?.volumeLevel ?? 'Volume Level',
              style: TextStyle(
                color: context.textPrimary,
                fontSize: 18.sp,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${(_currentVolume * 100).round()}%',
            style: TextStyle(
              color: AppColors.primaryLight,
              fontSize: 26.sp,
              fontWeight: FontWeight.bold,
            ),
          ),
          SizedBox(height: 16.h),
          SliderTheme(
            data: SliderThemeData(
              activeTrackColor: AppColors.primary,
              inactiveTrackColor: context.scaffoldBg,
              thumbColor: AppColors.primaryLight,
              overlayColor: AppColors.primary.withAlpha(30),
              trackHeight: 5.h,
            ),
            child: Slider(
              value: _currentVolume,
              min: 0.0,
              max: 1.0,
              onChanged: _updateVolume,
            ),
          ),
          SizedBox(height: 16.h),
          Wrap(
            spacing: 8.w,
            runSpacing: 8.h,
            alignment: WrapAlignment.center,
            children: _presets.map((level) {
              final label = level == 0.0
                  ? (l10n?.mute ?? 'Mute')
                  : '${(level * 100).toInt()}%';
              final isSelected = (_currentVolume - level).abs() < 0.05;
              return ChoiceChip(
                label: Text(label),
                selected: isSelected,
                selectedColor: AppColors.primary,
                backgroundColor: context.scaffoldBg,
                labelStyle: TextStyle(
                  color: isSelected ? Colors.white : context.textPrimary,
                  fontSize: 12.sp,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                ),
                onSelected: (_) => _updateVolume(level),
                showCheckmark: false,
              );
            }).toList(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            l10n?.done ?? 'Done',
            style: const TextStyle(
              color: AppColors.primary,
              fontSize: 14,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ],
    );
  }
}
