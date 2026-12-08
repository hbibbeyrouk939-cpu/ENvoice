import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/studio_audio_controller.dart';
import '../ffi/dsp_bindings.dart';
import '../theme/atelier_theme.dart';
import 'gold_chrome.dart';
import 'studio_gold_slider.dart';

enum _DeckSection {
  style('Style', Icons.auto_awesome_rounded),
  tone('Tone', Icons.tune_rounded),
  dynamics('Dynamics', Icons.bolt_rounded),
  space('Space', Icons.spatial_audio_off_rounded);

  const _DeckSection(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// Tactile lower editing deck for Atelier Voice (Phase 4.3).
///
/// Organizes all 8 real-time C++20 DSP stages into 4 thumb-friendly velvet tabs
/// (`Style`, `Tone`, `Dynamics`, `Space`) so the Acoustic Stage remains
/// anchored above without tedious scrolling through stacked cards.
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
          duration: const Duration(milliseconds: 200),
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
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'STUDIO RACK • 8-STAGE C++20 DSP',
                style: AtelierTypography.sectionKicker(pal),
              ),
              const SizedBox(height: 2),
              Text(
                params.bypassAll
                    ? 'Bypass Active (Listening to Raw Dry Audio)'
                    : 'Double-tap any fader to snap back to default',
                style: TextStyle(fontSize: 11, color: pal.textMuted),
              ),
            ],
          ),
        ),
        if (_isAnyModified(params) && editable)
          TextButton.icon(
            onPressed: _resetAll,
            style: TextButton.styleFrom(
              foregroundColor: pal.goldMid,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            icon: const Icon(Icons.restart_alt_rounded, size: 16),
            label: const Text(
              'Reset',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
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
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: pal.goldHairline),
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
                    params.stylePreset != AtelierStylePreset.standard,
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
  // Tab 1: 6 Signature Voiceover Styles (Stage 3)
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
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(
                'Signature Vocal Curves',
                style: AtelierTypography.cardTitle(pal),
              ),
              Text(
                params.stylePreset.displayName.toUpperCase(),
                style: AtelierTypography.sectionKicker(pal),
              ),
            ],
          ),
          const SizedBox(height: 12),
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
  // Tab 2: Smart 3-Band Tone EQ + Sub-Harmonic Warmth + 6.8 kHz De-Esser
  // ===========================================================================

  Widget _buildToneSection(
    AtelierPalette pal,
    AtelierDspParameters params,
    bool editable,
  ) {
    final String midsHint = params.midsDb < -0.1
        ? '310 Hz Mud Cut'
        : (params.midsDb > 0.1 ? '1.2 kHz Vocal Body' : '-310 Hz / +1.2 kHz');

    return VelvetCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'Smart Tone EQ & Broadcast Polish',
            style: AtelierTypography.cardTitle(pal),
          ),
          const SizedBox(height: 8),
          StudioGoldSlider(
            label: 'Bass',
            subtitle: '115 Hz Warm Bell',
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
            subtitle: '4 kHz Presence + 11 kHz Air',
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
          Divider(height: 18, color: pal.goldHairline),
          StudioGoldSlider(
            label: 'Warmth',
            subtitle: '60–220 Hz Even Harmonics',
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
            subtitle: '6.8 kHz Split-Band (Preserves Air)',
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
  // Tab 3: Boost Optical Maximizer & 4-Tier Manual Noise Reduction
  // ===========================================================================

  Widget _buildDynamicsSection(
    AtelierPalette pal,
    AtelierDspParameters params,
    bool editable,
  ) {
    final String nrTierLabel = _noiseTierLabel(params.noiseReduction);
    final String nrTierDetail = _noiseTierDetail(params.noiseReduction);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        VelvetCard(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    'Optical Maximizer & Limiter',
                    style: AtelierTypography.cardTitle(pal),
                  ),
                  Text(
                    '-1.0 dBTP',
                    style: AtelierTypography.sectionKicker(pal),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              StudioGoldSlider(
                label: 'Boost',
                subtitle: 'Optical Comp + Soft Clip + 4× Limiter',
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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    'Manual Noise Reduction',
                    style: AtelierTypography.cardTitle(pal),
                  ),
                  Text(
                    nrTierLabel,
                    style: AtelierTypography.sectionKicker(pal),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                nrTierDetail,
                style: TextStyle(fontSize: 11, color: pal.textSecondary),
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
                subtitle: '>4.5 kHz Consonant Guard Active',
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
  // Tab 4: Two Independent Parallel Buses — Studio Reverb & Ducking Echo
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
        // Bus 7A: Studio Reverb (Dattorro Diffused Tank)
        VelvetCard(
          highlighted: reverbActive,
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    'Studio Reverb (Dattorro)',
                    style: AtelierTypography.cardTitle(pal),
                  ),
                  Text(
                    _reverbSpecBadge(params.reverbSpace),
                    style: AtelierTypography.sectionKicker(pal),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Diffused Figure-of-Eight Tank • Independent Parallel Bus 7A',
                style: TextStyle(fontSize: 11, color: pal.textSecondary),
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
                  subtitle: 'Stereo Wet Return',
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
                  subtitle: 'RT60 Tail Length',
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
        // Bus 7B: Cinematic Ducking Echo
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
                          style: AtelierTypography.cardTitle(pal),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '300 Hz–3.2 kHz Band-Pass • 150 Hz Voice Sidechain',
                          style: TextStyle(
                            fontSize: 11,
                            color: pal.textSecondary,
                          ),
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
                  subtitle: 'Stereo Ping-Pong',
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
                  subtitle: 'Tape-Saturated Repeats',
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
                  subtitle: 'Suppresses Echo While Speaking',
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
                  subtitle: 'Blooms Cleanly in Pauses',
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
      return 'OFF • 0 MS';
    }
    if (amount <= 0.33) {
      return 'GENTLE • -10 dB';
    }
    if (amount <= 0.66) {
      return 'MEDIUM • -18 dB';
    }
    return 'STRONG • -28 dB';
  }

  static String _noiseTierDetail(double amount) {
    if (amount <= 0.005) {
      return 'Full bypass for quiet rooms (zero latency).';
    }
    if (amount <= 0.33) {
      return 'Light room hiss cleanup; preserves natural breath & ambiance.';
    }
    if (amount <= 0.66) {
      return 'Noise suppression + gentle -48 dBFS expander on pauses.';
    }
    return 'Deep fan/AC reduction + -42 dBFS 3.5:1 pause gate.';
  }

  static String _reverbSpecBadge(AtelierReverbSpace space) => switch (space) {
        AtelierReverbSpace.off => 'BYPASSED',
        AtelierReverbSpace.room => '30 MS PRE-DELAY',
        AtelierReverbSpace.hall => '38 MS PRE-DELAY',
        AtelierReverbSpace.cathedral => '45 MS PRE-DELAY',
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
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
          decoration: BoxDecoration(
            gradient: selected
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: <Color>[p.crimsonAccent, p.stageHaloTop],
                  )
                : null,
            borderRadius: BorderRadius.circular(12),
            border: selected
                ? Border.all(color: p.goldMid.withValues(alpha: 0.85))
                : null,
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
                    color: selected
                        ? (p.isDark ? p.goldBright : const Color(0xFFFFFFFF))
                        : p.textSecondary,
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
                          color: p.goldBright,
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
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: selected
                      ? (p.isDark ? p.goldBright : const Color(0xFFFFFFFF))
                      : p.textSecondary,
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
          borderRadius: BorderRadius.circular(16),
          onTap: enabled ? onTap : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 170),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              gradient: selected
                  ? LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: <Color>[p.crimsonAccent, p.stageHaloTop],
                    )
                  : null,
              color: selected ? null : p.surfaceElevated,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: selected ? p.goldMid : p.goldHairline,
                width: selected ? 1.3 : 1.0,
              ),
              boxShadow: selected && p.isDark
                  ? <BoxShadow>[
                      BoxShadow(
                        color: p.goldMid.withValues(alpha: 0.16),
                        blurRadius: 12,
                        spreadRadius: -2,
                      ),
                    ]
                  : null,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(
                      icon,
                      size: 16,
                      color: selected
                          ? (p.isDark ? p.goldBright : const Color(0xFFFFFFFF))
                          : p.goldMid,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        preset.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: selected
                              ? (p.isDark
                                  ? p.goldBright
                                  : const Color(0xFFFFFFFF))
                              : p.textPrimary,
                        ),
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
                    fontSize: 10.5,
                    color: selected
                        ? (p.isDark
                            ? p.textPrimary.withValues(alpha: 0.85)
                            : const Color(0xE6FFFFFF))
                        : p.textMuted,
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
            'Balanced Broadcast',
          ),
        AtelierStylePreset.natural => (
            Icons.spa_outlined,
            'Transparent Documentary',
          ),
        AtelierStylePreset.thump => (
            Icons.graphic_eq_rounded,
            'Punchy Chest +3.5 dB',
          ),
        AtelierStylePreset.amped => (
            Icons.flash_on_rounded,
            'Crisp High-Energy Air',
          ),
        AtelierStylePreset.lyric => (
            Icons.record_voice_over_rounded,
            'Clear Articulation',
          ),
        AtelierStylePreset.deep => (
            Icons.nights_stay_rounded,
            'Cinematic Bass +4 dB',
          ),
      };
}
