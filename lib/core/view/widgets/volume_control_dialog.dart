import 'package:flutter/material.dart';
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
    final screenSize = MediaQuery.sizeOf(context);
    final isLandscape = screenSize.width > screenSize.height;

    return AlertDialog(
      scrollable: true,
      backgroundColor: context.cardBg,
      insetPadding: EdgeInsets.symmetric(
        horizontal: isLandscape ? 24 : 24,
        vertical: isLandscape ? 12 : 24,
      ),
      titlePadding: isLandscape
          ? const EdgeInsets.fromLTRB(18, 12, 18, 4)
          : const EdgeInsets.fromLTRB(22, 18, 22, 8),
      contentPadding: isLandscape
          ? const EdgeInsets.fromLTRB(18, 4, 18, 4)
          : const EdgeInsets.fromLTRB(22, 8, 22, 12),
      actionsPadding: isLandscape
          ? const EdgeInsets.fromLTRB(16, 0, 16, 8)
          : const EdgeInsets.fromLTRB(20, 0, 20, 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(isLandscape ? 16 : 20),
        side: BorderSide(
          color: context.isDark
              ? Colors.white.withValues(alpha: 0.1)
              : Colors.black.withValues(alpha: 0.1),
        ),
      ),
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            _currentVolume == 0.0
                ? Icons.volume_off_rounded
                : Icons.volume_up_rounded,
            color: AppColors.primaryLight,
            size: isLandscape ? 20 : 22,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              l10n?.volumeLevel ?? 'Volume Level',
              style: TextStyle(
                color: context.textPrimary,
                fontSize: isLandscape ? 16 : 18,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: isLandscape ? 320 : 340,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${(_currentVolume * 100).round()}%',
              style: TextStyle(
                color: AppColors.primaryLight,
                fontSize: isLandscape ? 20 : 24,
                fontWeight: FontWeight.bold,
              ),
            ),
            SizedBox(height: isLandscape ? 4 : 12),
            SliderTheme(
              data: SliderThemeData(
                activeTrackColor: AppColors.primary,
                inactiveTrackColor: context.scaffoldBg,
                thumbColor: AppColors.primaryLight,
                overlayColor: AppColors.primary.withAlpha(30),
                trackHeight: isLandscape ? 4 : 5,
                thumbShape: RoundSliderThumbShape(
                  enabledThumbRadius: isLandscape ? 8 : 10,
                ),
                overlayShape: RoundSliderOverlayShape(
                  overlayRadius: isLandscape ? 14 : 18,
                ),
              ),
              child: Slider(
                value: _currentVolume,
                min: 0.0,
                max: 1.0,
                onChanged: _updateVolume,
              ),
            ),
            SizedBox(height: isLandscape ? 6 : 12),
            Wrap(
              spacing: isLandscape ? 6 : 8,
              runSpacing: isLandscape ? 6 : 8,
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
                  visualDensity: isLandscape
                      ? VisualDensity.compact
                      : VisualDensity.standard,
                  materialTapTargetSize: isLandscape
                      ? MaterialTapTargetSize.shrinkWrap
                      : MaterialTapTargetSize.padded,
                  labelPadding: isLandscape
                      ? const EdgeInsets.symmetric(horizontal: 6)
                      : null,
                  labelStyle: TextStyle(
                    color: isSelected ? Colors.white : context.textPrimary,
                    fontSize: isLandscape ? 11.5 : 12,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                  ),
                  onSelected: (_) => _updateVolume(level),
                  showCheckmark: false,
                );
              }).toList(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          style: isLandscape
              ? TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                )
              : null,
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            l10n?.done ?? 'Done',
            style: TextStyle(
              color: AppColors.primary,
              fontSize: isLandscape ? 13 : 14,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ],
    );
  }
}
