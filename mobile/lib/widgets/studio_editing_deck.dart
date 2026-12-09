import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/studio_audio_controller.dart';
import '../ffi/dsp_bindings.dart';
import '../theme/atelier_theme.dart';
import '../theme/editorial_assets.dart';
import 'editorial_components.dart';
import 'gold_chrome.dart';
import 'studio_gold_slider.dart';

enum _DeckSection {
  style('Style', Icons.auto_awesome_outlined),
  tone('Tone', Icons.tune_rounded),
  dynamics('Dynamics', Icons.bolt_rounded),
  space('Space', Icons.spatial_audio_off_rounded);

  const _DeckSection(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// Editorial 4-tab studio processing rack covering Screens 2–5:
///   - Screen 2: Signature Vocal Curves (6 presets)
///   - Screen 3: Smart Tone EQ, Analog Warmth & 6.8 kHz Split-Band De-Esser
///   - Screen 4: Optical Maximizer & 8-Band Spectral Noise Reduction
///   - Screen 5: Dattorro Studio Reverb & Cinematic Ducking Echo
class StudioEditingDeck extends StatefulWidget {
  const StudioEditingDeck({
    required this.controller,
    super.key,
  });

  final StudioAudioController controller;

  @override
  State<StudioEditingDeck> createState() => _StudioEditingDeckState();
}

class _StudioEditingDeckState extends State<StudioEditingDeck> {
  static const AtelierDspParameters _defaults = AtelierDspParameters();
  _DeckSection _activeSection = _DeckSection.style;

  bool _isToneModified(AtelierDspParameters p) =>
      p.bassDb.abs() > 0.05 ||
      p.midsDb.abs() > 0.05 ||
      p.trebleDb.abs() > 0.05 ||
      (p.warmthAmount - _defaults.warmthAmount).abs() > 0.02 ||
      (p.deesserAmount - _defaults.deesserAmount).abs() > 0.02;

  bool _isDynamicsModified(AtelierDspParameters p) =>
      (p.boostLevel - _defaults.boostLevel).abs() > 0.1 ||
      p.noiseReduction > 0.01;

  bool _isSpaceActive(AtelierDspParameters p) =>
      (p.reverbSpace != AtelierReverbSpace.off && p.reverbMix > 0.01) ||
      (p.echoEnabled && p.echoMix > 0.01);

  bool _isAnyModified(AtelierDspParameters p) =>
      p.stylePreset != _defaults.stylePreset ||
      _isToneModified(p) ||
      _isDynamicsModified(p) ||
      _isSpaceActive(p);

  void _resetAll() {
    unawaited(HapticFeedback.mediumImpact());
    widget.controller.updateParams(
      _defaults.copyWith(bypassAll: widget.controller.params.bypassAll),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AtelierPalette pal = context.atelier;
    final AtelierDspParameters params = widget.controller.params;
    final bool editable = !widget.controller.isRecording;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _buildDeckHeader(pal, params, editable),
        const SizedBox(height: 10),
        _buildSectionTabBar(pal, params),
        const SizedBox(height: 12),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: KeyedSubtree(
            key: ValueKey<_DeckSection>(_activeSection),
            child: switch (_activeSection) {
              _DeckSection.style => _buildStyleSection(pal, params, editable),
              _DeckSection.tone => _buildToneSection(pal, params, editable),
              _DeckSection.dynamics =>
                _buildDynamicsSection(pal, params, editable),
              _DeckSection.space => _buildSpaceSection(pal, params, editable),
            },
          ),
        ),
      ],
    );
  }

  Widget _buildDeckHeader(
    AtelierPalette pal,
    AtelierDspParameters params,
    bool editable,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Processing Rack',
                style: AtelierTypography.editorialHeadline(pal, size: 17),
              ),
              const SizedBox(height: 2),
              Text(
                params.bypassAll
                    ? 'Dry bypass active — monitoring unprocessed source'
                    : 'Double-tap any fader to snap back to neutral',
                style: AtelierTypography.bodyMuted(pal, size: 11.5),
              ),
            ],
          ),
        ),
        if (_isAnyModified(params) && editable)
          TextButton.icon(
            onPressed: _resetAll,
            style: TextButton.styleFrom(
              foregroundColor: pal.crimsonAccent,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            icon: const Icon(Icons.restart_alt_rounded, size: 16),
            label: Text(
              'Reset',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: pal.isDark ? pal.goldBright : pal.crimsonAccent,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildSectionTabBar(
    AtelierPalette pal,
    AtelierDspParameters params,
  ) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: pal.surface,
        borderRadius: BorderRadius.circular(AtelierRadius.control),
        border: Border.all(color: pal.borderSubtle),
      ),
      child: Row(
        children: <Widget>[
          for (final _DeckSection sec in _DeckSection.values)
            Expanded(
              child: _DeckTabButton(
                section: sec,
                selected: _activeSection == sec,
                hasActiveBadge: switch (sec) {
                  _DeckSection.style =>
                    params.stylePreset != AtelierStylePreset.natural,
                  _DeckSection.tone => _isToneModified(params),
                  _DeckSection.dynamics => _isDynamicsModified(params),
                  _DeckSection.space => _isSpaceActive(params),
                },
                onTap: () {
                  unawaited(HapticFeedback.selectionClick());
                  setState(() {
                    _activeSection = sec;
                  });
                },
              ),
            ),
        ],
      ),
    );
  }

  // ===========================================================================
  // Screen 2: Signature Vocal Curves (Stage 3 — 6 Voicings)
  // ===========================================================================

  Widget _buildStyleSection(
    AtelierPalette pal,
    AtelierDspParameters params,
    bool editable,
  ) {
    return VelvetCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          EditorialSectionHeader(
            title: 'Signature Vocal Curves',
            subtitle: 'Six studio voicings calibrated for speech clarity',
            trailing: EditorialStateBadge(
              label: params.stylePreset.displayName,
              tone: params.stylePreset == AtelierStylePreset.natural
                  ? EditorialBadgeTone.neutral
                  : EditorialBadgeTone.active,
            ),
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (BuildContext _, BoxConstraints constraints) {
              const double gap = 10.0;
              final double cardWidth = (constraints.maxWidth - gap) * 0.5;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: <Widget>[
                  for (final AtelierStylePreset preset
                      in AtelierStylePreset.values)
                    SizedBox(
                      width: cardWidth,
                      child: _StylePresetTile(
                        preset: preset,
                        selected: params.stylePreset == preset,
                        enabled: editable,
                        onTap: () {
                          unawaited(HapticFeedback.selectionClick());
                          widget.controller.updateParams(
                            params.copyWith(stylePreset: preset),
                          );
                        },
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // Screen 3: Smart 3-Band Tone EQ + Analog Warmth + 6.8 kHz Split-Band De-Esser
  // ===========================================================================

  Widget _buildToneSection(
    AtelierPalette pal,
    AtelierDspParameters params,
    bool editable,
  ) {
    final String midsHint = params.midsDb < -0.1
        ? '310 Hz boxiness cut'
        : (params.midsDb > 0.1 ? '1.35 kHz vocal body' : '-310 Hz / +1.35 kHz');

    return VelvetCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          EditorialSectionHeader(
            title: 'Tone & Broadcast Polish',
            subtitle: '3-band studio EQ, analog warmth, and split-band de-esser',
            asset: EditorialAsset.toneEqConsole,
            activeAccent: _isToneModified(params),
          ),
          const SizedBox(height: 12),
          Divider(height: 1, color: pal.borderSubtle),
          const SizedBox(height: 6),
          StudioGoldSlider(
            label: 'Bass',
            subtitle: '115 Hz warm bell',
            valueText: _fmtDb(params.bassDb),
            value: params.bassDb,
            min: -6.0,
            max: 6.0,
            defaultValue: _defaults.bassDb,
            bipolar: true,
            enabled: editable,
            onChanged: (double v) =>
                widget.controller.updateParams(params.copyWith(bassDb: v)),
          ),
          StudioGoldSlider(
            label: 'Mids',
            subtitle: midsHint,
            valueText: _fmtDb(params.midsDb),
            value: params.midsDb,
            min: -6.0,
            max: 6.0,
            defaultValue: _defaults.midsDb,
            bipolar: true,
            enabled: editable,
            onChanged: (double v) =>
                widget.controller.updateParams(params.copyWith(midsDb: v)),
          ),
          StudioGoldSlider(
            label: 'Treble',
            subtitle: '3.8 kHz presence & 10.5 kHz air',
            valueText: _fmtDb(params.trebleDb),
            value: params.trebleDb,
            min: -6.0,
            max: 6.0,
            defaultValue: _defaults.trebleDb,
            bipolar: true,
            enabled: editable,
            onChanged: (double v) =>
                widget.controller.updateParams(params.copyWith(trebleDb: v)),
          ),
          Divider(height: 20, color: pal.borderSubtle),
          StudioGoldSlider(
            label: 'Warmth',
            subtitle: '60–260 Hz even harmonics',
            valueText: '${(params.warmthAmount * 100).round()}%',
            value: params.warmthAmount,
            min: 0.0,
            max: 1.0,
            defaultValue: _defaults.warmthAmount,
            enabled: editable,
            onChanged: (double v) => widget.controller
                .updateParams(params.copyWith(warmthAmount: v)),
          ),
          StudioGoldSlider(
            label: 'De-Esser',
            subtitle: '6.8 kHz split-band (preserves air)',
            valueText: '${(params.deesserAmount * 100).round()}%',
            value: params.deesserAmount,
            min: 0.0,
            max: 1.0,
            defaultValue: _defaults.deesserAmount,
            enabled: editable,
            onChanged: (double v) => widget.controller
                .updateParams(params.copyWith(deesserAmount: v)),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // Screen 4: Optical Maximizer & 8-Band Spectral Noise Reduction
  // ===========================================================================

  Widget _buildDynamicsSection(
    AtelierPalette pal,
    AtelierDspParameters params,
    bool editable,
  ) {
    final String nrTierLabel = _noiseTierLabel(params.noiseReduction);
    final String nrTierDetail = _noiseTierDetail(params.noiseReduction);
    final bool nrActive = params.noiseReduction > 0.005;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        VelvetCard(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              EditorialSectionHeader(
                title: 'Optical Maximizer',
                subtitle: 'LA-2A leveling, transparent soft clip & 4× limiter',
                asset: EditorialAsset.dynamicsTubeComp,
                activeAccent: params.boostLevel > 0.1,
                trailing: const EditorialStateBadge(
                  label: '-1.0 dBTP',
                  tone: EditorialBadgeTone.neutral,
                ),
              ),
              const SizedBox(height: 10),
              StudioGoldSlider(
                label: 'Boost',
                subtitle: '0.0 keeps original uncompressed dynamics',
                valueText: params.boostLevel.toStringAsFixed(1),
                value: params.boostLevel,
                min: 0.0,
                max: 10.0,
                defaultValue: _defaults.boostLevel,
                enabled: editable,
                onChanged: (double v) => widget.controller
                    .updateParams(params.copyWith(boostLevel: v)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        VelvetCard(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          highlighted: nrActive,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              EditorialSectionHeader(
                title: 'Spectral Noise Reduction',
                subtitle: nrTierDetail,
                trailing: EditorialStateBadge(
                  label: nrTierLabel,
                  tone: nrActive
                      ? EditorialBadgeTone.active
                      : EditorialBadgeTone.neutral,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  _nrTierChip(
                    label: 'Off',
                    selected: params.noiseReduction <= 0.005,
                    enabled: editable,
                    target: 0.0,
                    params: params,
                  ),
                  _nrTierChip(
                    label: 'Gentle',
                    selected: params.noiseReduction > 0.005 &&
                        params.noiseReduction <= 0.33,
                    enabled: editable,
                    target: 0.25,
                    params: params,
                  ),
                  _nrTierChip(
                    label: 'Medium',
                    selected: params.noiseReduction > 0.33 &&
                        params.noiseReduction <= 0.66,
                    enabled: editable,
                    target: 0.55,
                    params: params,
                  ),
                  _nrTierChip(
                    label: 'Strong',
                    selected: params.noiseReduction > 0.66,
                    enabled: editable,
                    target: 0.88,
                    params: params,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              StudioGoldSlider(
                label: 'Amount',
                subtitle: '8-band Wiener + mouth-click & consonant guard',
                valueText: '${(params.noiseReduction * 100).round()}%',
                value: params.noiseReduction,
                min: 0.0,
                max: 1.0,
                defaultValue: _defaults.noiseReduction,
                enabled: editable,
                onChanged: (double v) => widget.controller
                    .updateParams(params.copyWith(noiseReduction: v)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _nrTierChip({
    required String label,
    required bool selected,
    required bool enabled,
    required double target,
    required AtelierDspParameters params,
  }) {
    return GoldPillChip(
      label: label,
      selected: selected,
      onTap: () {
        if (!enabled) {
          return;
        }
        widget.controller.updateParams(params.copyWith(noiseReduction: target));
      },
    );
  }

  // ===========================================================================
  // Screen 5: Studio Reverb (Dattorro) & Cinematic Ducking Echo
  // ===========================================================================

  Widget _buildSpaceSection(
    AtelierPalette pal,
    AtelierDspParameters params,
    bool editable,
  ) {
    final bool reverbActive = params.reverbSpace != AtelierReverbSpace.off;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        VelvetCard(
          highlighted: reverbActive,
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              EditorialSectionHeader(
                title: 'Studio Reverb',
                subtitle: 'Dattorro diffused figure-of-eight acoustic chamber',
                asset: EditorialAsset.spaceAcousticHall,
                activeAccent: reverbActive,
                trailing: EditorialStateBadge(
                  label: _reverbSpecBadge(params.reverbSpace),
                  tone: reverbActive
                      ? EditorialBadgeTone.active
                      : EditorialBadgeTone.neutral,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final AtelierReverbSpace space
                      in AtelierReverbSpace.values)
                    GoldPillChip(
                      label: space.displayName,
                      selected: params.reverbSpace == space,
                      onTap: () {
                        if (!editable) {
                          return;
                        }
                        final double mix = space == AtelierReverbSpace.off
                            ? 0.0
                            : (params.reverbMix < 0.05
                                ? 0.14
                                : params.reverbMix);
                        widget.controller.updateParams(
                          params.copyWith(reverbSpace: space, reverbMix: mix),
                        );
                      },
                    ),
                ],
              ),
              if (reverbActive) ...<Widget>[
                const SizedBox(height: 8),
                StudioGoldSlider(
                  label: 'Reverb Mix',
                  subtitle: 'Stereo wet return',
                  valueText: '${(params.reverbMix * 100).round()}%',
                  value: params.reverbMix,
                  min: 0.0,
                  max: 0.6,
                  defaultValue: 0.14,
                  enabled: editable,
                  onChanged: (double v) => widget.controller
                      .updateParams(params.copyWith(reverbMix: v)),
                ),
                StudioGoldSlider(
                  label: 'Decay',
                  subtitle: 'RT60 tail length',
                  valueText: '${(params.reverbDecay * 100).round()}%',
                  value: params.reverbDecay,
                  min: 0.0,
                  max: 1.0,
                  defaultValue: _defaults.reverbDecay,
                  enabled: editable,
                  onChanged: (double v) => widget.controller
                      .updateParams(params.copyWith(reverbDecay: v)),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        VelvetCard(
          highlighted: params.echoEnabled,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Cinematic Ducking Echo',
                          style: AtelierTypography.editorialHeadline(
                            pal,
                            size: 15.5,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '300 Hz–3.2 kHz band-pass with 150 Hz voice sidechain',
                          style: AtelierTypography.bodyMuted(pal, size: 11.5),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: params.echoEnabled,
                    onChanged: editable
                        ? (bool enabled) {
                            unawaited(HapticFeedback.selectionClick());
                            widget.controller.updateParams(
                              params.copyWith(echoEnabled: enabled),
                            );
                          }
                        : null,
                  ),
                ],
              ),
              if (params.echoEnabled) ...<Widget>[
                const SizedBox(height: 6),
                StudioGoldSlider(
                  label: 'Delay Time',
                  subtitle: 'Stereo ping-pong',
                  valueText: '${params.echoTimeMs.round()} ms',
                  value: params.echoTimeMs,
                  min: 280.0,
                  max: 500.0,
                  defaultValue: _defaults.echoTimeMs,
                  enabled: editable,
                  onChanged: (double v) => widget.controller
                      .updateParams(params.copyWith(echoTimeMs: v)),
                ),
                StudioGoldSlider(
                  label: 'Feedback',
                  subtitle: 'Tape-saturated repeats',
                  valueText: '${(params.echoFeedback * 100).round()}%',
                  value: params.echoFeedback,
                  min: 0.0,
                  max: 0.65,
                  defaultValue: _defaults.echoFeedback,
                  enabled: editable,
                  onChanged: (double v) => widget.controller
                      .updateParams(params.copyWith(echoFeedback: v)),
                ),
                StudioGoldSlider(
                  label: 'Ducking',
                  subtitle: 'Suppresses echo while speaking',
                  valueText: '${(params.echoDuckingDepth * 100).round()}%',
                  value: params.echoDuckingDepth,
                  min: 0.0,
                  max: 1.0,
                  defaultValue: _defaults.echoDuckingDepth,
                  enabled: editable,
                  onChanged: (double v) => widget.controller
                      .updateParams(params.copyWith(echoDuckingDepth: v)),
                ),
                StudioGoldSlider(
                  label: 'Echo Mix',
                  subtitle: 'Blooms cleanly in pauses',
                  valueText: '${(params.echoMix * 100).round()}%',
                  value: params.echoMix,
                  min: 0.0,
                  max: 0.6,
                  defaultValue: _defaults.echoMix,
                  enabled: editable,
                  onChanged: (double v) => widget.controller
                      .updateParams(params.copyWith(echoMix: v)),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  static String _fmtDb(double db) {
    final String sign = db > 0.05 ? '+' : '';
    return '$sign${db.toStringAsFixed(1)} dB';
  }

  static String _noiseTierLabel(double amount) {
    if (amount <= 0.005) {
      return 'Off';
    }
    if (amount <= 0.33) {
      return 'Gentle -12 dB';
    }
    if (amount <= 0.66) {
      return 'Medium -20 dB';
    }
    return 'Strong -30 dB';
  }

  static String _noiseTierDetail(double amount) {
    if (amount <= 0.005) {
      return 'Bypassed for quiet booths (zero latency).';
    }
    if (amount <= 0.33) {
      return '8-band spectral clean and gentle mouth-click guard.';
    }
    if (amount <= 0.66) {
      return '8-band Wiener clean, de-click, and smooth pause expander.';
    }
    return 'Deep fan/AC removal, strong de-click, and 3.2:1 pause gate.';
  }

  static String _reverbSpecBadge(AtelierReverbSpace space) => switch (space) {
        AtelierReverbSpace.off => 'Off',
        AtelierReverbSpace.room => '30 ms pre',
        AtelierReverbSpace.hall => '38 ms pre',
        AtelierReverbSpace.cathedral => '45 ms pre',
      };
}

class _DeckTabButton extends StatelessWidget {
  const _DeckTabButton({
    required this.section,
    required this.selected,
    required this.hasActiveBadge,
    required this.onTap,
  });

  final _DeckSection section;
  final bool selected;
  final bool hasActiveBadge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AtelierRadius.chip),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
          decoration: BoxDecoration(
            color: selected ? p.crimsonAccent : Colors.transparent,
            borderRadius: BorderRadius.circular(AtelierRadius.chip),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Stack(
                clipBehavior: Clip.none,
                children: <Widget>[
                  Icon(
                    section.icon,
                    size: 18,
                    color: selected ? p.onBurgundy : p.textSecondary,
                  ),
                  if (hasActiveBadge)
                    Positioned(
                      top: -2,
                      right: -5,
                      child: Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: selected ? p.goldBright : p.goldMid,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                section.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  color: selected ? p.onBurgundy : p.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StylePresetTile extends StatelessWidget {
  const _StylePresetTile({
    required this.preset,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final AtelierStylePreset preset;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    final (IconData icon, String tagline) = _metaFor(preset);

    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(AtelierRadius.control),
          onTap: enabled ? onTap : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
            decoration: BoxDecoration(
              color: selected ? p.crimsonAccent : p.surfaceElevated,
              borderRadius: BorderRadius.circular(AtelierRadius.control),
              border: Border.all(
                color: selected
                    ? (p.isDark
                        ? p.goldMid.withValues(alpha: 0.72)
                        : p.crimsonAccent)
                    : p.borderSubtle,
                width: 1.0,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(
                      icon,
                      size: 16,
                      color: selected ? p.goldBright : p.goldText,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        preset.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: selected ? p.onBurgundy : p.textPrimary,
                        ),
                      ),
                    ),
                    if (selected)
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: p.goldBright,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 5),
                Text(
                  tagline,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: selected
                        ? p.onBurgundy.withValues(alpha: 0.82)
                        : p.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static (IconData, String) _metaFor(AtelierStylePreset preset) =>
      switch (preset) {
        AtelierStylePreset.standard => (
            Icons.mic_external_on_rounded,
            'Balanced broadcast',
          ),
        AtelierStylePreset.natural => (
            Icons.spa_outlined,
            'Transparent source',
          ),
        AtelierStylePreset.thump => (
            Icons.graphic_eq_rounded,
            'Punchy chest +4.0 dB',
          ),
        AtelierStylePreset.amped => (
            Icons.flash_on_rounded,
            'Crisp high-energy air',
          ),
        AtelierStylePreset.lyric => (
            Icons.record_voice_over_rounded,
            'Clear articulation',
          ),
        AtelierStylePreset.deep => (
            Icons.nights_stay_rounded,
            'Cinematic bass +4.8 dB',
          ),
      };
}
