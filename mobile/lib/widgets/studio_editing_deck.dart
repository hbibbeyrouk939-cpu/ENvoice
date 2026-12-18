import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/studio_audio_controller.dart';
import '../ffi/dsp_bindings.dart';
import '../theme/atelier_theme.dart';
import 'gold_chrome.dart';
import 'studio_gold_slider.dart';

/// Compact Precision Manual Rack wired directly to the upgraded C++20 engine:
///   - One-tap Flagship `Broadcast Ref` preset (`ATELIER_STYLE_BROADCAST = 6`)
///     + secondary studio presets (`Natural`, `Standard`, `Lyric`, `Thump`, `Deep`, `Amped`)
///   - Direct precision faders: `Clean`, `Tone`, `Body`, `De-Ess`, `Level`, `Air`
///   - Collapsible `Warmth & Spatial Bus` drawer preserving Dattorro Reverb & Ducking Echo.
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
  bool _showSpatialDrawer = false;

  static const List<AtelierStylePreset> _orderedPresets = <AtelierStylePreset>[
    AtelierStylePreset.broadcast,
    AtelierStylePreset.natural,
    AtelierStylePreset.standard,
    AtelierStylePreset.lyric,
    AtelierStylePreset.thump,
    AtelierStylePreset.deep,
    AtelierStylePreset.amped,
  ];

  bool _isAnyModified(AtelierDspParameters p) =>
      p.stylePreset != _defaults.stylePreset ||
      p.bassDb.abs() > 0.05 ||
      p.midsDb.abs() > 0.05 ||
      p.trebleDb.abs() > 0.05 ||
      p.warmthAmount > 0.02 ||
      p.deesserAmount > 0.02 ||
      p.boostLevel > 0.05 ||
      p.noiseReduction > 0.01 ||
      p.hasSpatialTail;

  void _applyBroadcastPreset() {
    unawaited(HapticFeedback.mediumImpact());
    widget.controller.updateParams(
      AtelierDspParameters.broadcastReference.copyWith(
        bypassAll: false,
      ),
    );
  }

  void _resetAll() {
    unawaited(HapticFeedback.lightImpact());
    widget.controller.updateParams(
      _defaults.copyWith(bypassAll: false),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    final AtelierDspParameters params = widget.controller.params;
    final bool editable = !widget.controller.isRecording;
    final bool isBroadcast =
        params.stylePreset == AtelierStylePreset.broadcast && !params.bypassAll;

    final String toneHint = params.midsDb < -0.1
        ? '310 Hz mud cut'
        : (params.midsDb > 0.1 ? '1.35 kHz presence' : '310 Hz / 1.35 kHz');

    return VelvetCard(
      padding: const EdgeInsets.all(14),
      highlighted: isBroadcast,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Top row: Flagship Broadcast Preset + Reset
          Row(
            children: <Widget>[
              Expanded(
                child: LiquidGoldButton(
                  height: 40,
                  secondary: !isBroadcast,
                  icon: Icons.graphic_eq_rounded,
                  label: isBroadcast
                      ? 'Broadcast Reference Active'
                      : 'Engage Broadcast Preset',
                  onPressed: editable ? _applyBroadcastPreset : null,
                ),
              ),
              if (_isAnyModified(params) && editable) ...<Widget>[
                const SizedBox(width: 8),
                IconButton(
                  tooltip: 'Reset Rack to Flat Natural',
                  onPressed: _resetAll,
                  style: IconButton.styleFrom(
                    backgroundColor: p.tactile,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AtelierRadius.chip),
                      side: BorderSide(color: p.hairlineStrong),
                    ),
                  ),
                  icon: Icon(
                    Icons.restart_alt_rounded,
                    size: 18,
                    color: p.textSecondary,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          // Compact horizontal voicing preset strip
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: <Widget>[
                for (final AtelierStylePreset preset in _orderedPresets) ...<Widget>[
                  GoldPillChip(
                    label: preset.displayName,
                    selected: params.stylePreset == preset,
                    onTap: () {
                      if (!editable) {
                        return;
                      }
                      widget.controller.updateParams(
                        params.copyWith(
                          stylePreset: preset,
                          bypassAll: false,
                        ),
                      );
                    },
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          Divider(height: 1, color: p.hairline),
          const SizedBox(height: 6),
          // 1. CLEAN (Non-Gating 8-Band Wiener + De-Click, -58..-62 dBFS floor)
          StudioGoldSlider(
            label: 'Clean',
            subtitle: '8-band Wiener · -60 dBFS organic floor',
            valueText: '${(params.noiseReduction * 100).round()}%',
            value: params.noiseReduction,
            min: 0.0,
            max: 1.0,
            defaultValue: _defaults.noiseReduction,
            enabled: editable,
            onChanged: (double v) => widget.controller.updateParams(
              params.copyWith(noiseReduction: v, bypassAll: false),
            ),
          ),
          // 2. TONE (Low-Mid Mud Trim / Mid Body)
          StudioGoldSlider(
            label: 'Tone',
            subtitle: toneHint,
            valueText: _fmtDb(params.midsDb),
            value: params.midsDb,
            min: -6.0,
            max: 6.0,
            defaultValue: _defaults.midsDb,
            bipolar: true,
            enabled: editable,
            onChanged: (double v) => widget.controller.updateParams(
              params.copyWith(midsDb: v, bypassAll: false),
            ),
          ),
          // 3. CHEST / LOW BODY (115 Hz Bell)
          StudioGoldSlider(
            label: 'Chest',
            subtitle: '115 Hz condenser weight',
            valueText: _fmtDb(params.bassDb),
            value: params.bassDb,
            min: -6.0,
            max: 6.0,
            defaultValue: _defaults.bassDb,
            bipolar: true,
            enabled: editable,
            onChanged: (double v) => widget.controller.updateParams(
              params.copyWith(bassDb: v, bypassAll: false),
            ),
          ),
          // 4. DE-ESS (5.5 - 8.5 kHz Split-Band Arabic De-Esser)
          StudioGoldSlider(
            label: 'De-Ess',
            subtitle: '5.5–8.5 kHz split-band',
            valueText: '${(params.deesserAmount * 100).round()}%',
            value: params.deesserAmount,
            min: 0.0,
            max: 1.0,
            defaultValue: _defaults.deesserAmount,
            enabled: editable,
            onChanged: (double v) => widget.controller.updateParams(
              params.copyWith(deesserAmount: v, bypassAll: false),
            ),
          ),
          // 5. LEVEL (Optical Compressor + -1.0 dBTP 4x True-Peak Limiter)
          StudioGoldSlider(
            label: 'Level',
            subtitle: 'Optical comp · -1.0 dBTP cap',
            valueText: params.boostLevel.toStringAsFixed(1),
            value: params.boostLevel,
            min: 0.0,
            max: 10.0,
            defaultValue: _defaults.boostLevel,
            enabled: editable,
            onChanged: (double v) => widget.controller.updateParams(
              params.copyWith(boostLevel: v, bypassAll: false),
            ),
          ),
          // 6. AIR (3.8 kHz Presence + 10.5 kHz Condenser Air Shelf)
          StudioGoldSlider(
            label: 'Air',
            subtitle: '3.8 kHz presence & 10.5 kHz shelf',
            valueText: _fmtDb(params.trebleDb),
            value: params.trebleDb,
            min: -6.0,
            max: 6.0,
            defaultValue: _defaults.trebleDb,
            bipolar: true,
            enabled: editable,
            onChanged: (double v) => widget.controller.updateParams(
              params.copyWith(trebleDb: v, bypassAll: false),
            ),
          ),
          const SizedBox(height: 6),
          Divider(height: 1, color: p.hairline),
          const SizedBox(height: 6),
          // Compact expandable drawer for Warmth, Dattorro Reverb, and Ducking Echo
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              unawaited(HapticFeedback.selectionClick());
              setState(() {
                _showSpatialDrawer = !_showSpatialDrawer;
              });
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: <Widget>[
                  Icon(
                    _showSpatialDrawer
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 18,
                    color: p.cyan,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Warmth & Spatial Aux (Reverb / Echo)',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: params.hasSpatialTail || params.warmthAmount > 0.02
                          ? p.cyan
                          : p.textSecondary,
                    ),
                  ),
                  const Spacer(),
                  if (params.hasSpatialTail)
                    Text(
                      'ACTIVE',
                      style: AtelierTypography.meterValue(
                        p,
                        size: 10.0,
                        color: p.cyan,
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_showSpatialDrawer) ...<Widget>[
            const SizedBox(height: 6),
            StudioGoldSlider(
              label: 'Warmth',
              subtitle: '60–260 Hz triode harmonics',
              valueText: '${(params.warmthAmount * 100).round()}%',
              value: params.warmthAmount,
              min: 0.0,
              max: 1.0,
              defaultValue: _defaults.warmthAmount,
              enabled: editable,
              onChanged: (double v) => widget.controller.updateParams(
                params.copyWith(warmthAmount: v, bypassAll: false),
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final AtelierReverbSpace space
                    in AtelierReverbSpace.values)
                  GoldPillChip(
                    label: 'Rev: ${space.displayName}',
                    selected: params.reverbSpace == space,
                    onTap: () {
                      if (!editable) {
                        return;
                      }
                      final double mix = space == AtelierReverbSpace.off
                          ? 0.0
                          : (params.reverbMix < 0.05 ? 0.12 : params.reverbMix);
                      widget.controller.updateParams(
                        params.copyWith(
                          reverbSpace: space,
                          reverbMix: mix,
                          bypassAll: false,
                        ),
                      );
                    },
                  ),
              ],
            ),
            if (params.reverbSpace != AtelierReverbSpace.off) ...<Widget>[
              StudioGoldSlider(
                label: 'Rev Mix',
                subtitle: 'Dattorro stereo return',
                valueText: '${(params.reverbMix * 100).round()}%',
                value: params.reverbMix,
                min: 0.0,
                max: 0.6,
                defaultValue: 0.12,
                enabled: editable,
                onChanged: (double v) => widget.controller.updateParams(
                  params.copyWith(reverbMix: v),
                ),
              ),
              StudioGoldSlider(
                label: 'Decay',
                subtitle: 'RT60 tail',
                valueText: '${(params.reverbDecay * 100).round()}%',
                value: params.reverbDecay,
                min: 0.0,
                max: 1.0,
                defaultValue: _defaults.reverbDecay,
                enabled: editable,
                onChanged: (double v) => widget.controller.updateParams(
                  params.copyWith(reverbDecay: v),
                ),
              ),
            ],
            const SizedBox(height: 4),
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    'Ducking Echo (300 Hz–3.2 kHz)',
                    style: TextStyle(
                      fontSize: 12.0,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                ),
                Switch(
                  value: params.echoEnabled,
                  onChanged: editable
                      ? (bool on) {
                          unawaited(HapticFeedback.selectionClick());
                          widget.controller.updateParams(
                            params.copyWith(echoEnabled: on, bypassAll: false),
                          );
                        }
                      : null,
                ),
              ],
            ),
            if (params.echoEnabled) ...<Widget>[
              StudioGoldSlider(
                label: 'Delay',
                subtitle: 'Ping-pong ms',
                valueText: '${params.echoTimeMs.round()} ms',
                value: params.echoTimeMs,
                min: 280.0,
                max: 500.0,
                defaultValue: _defaults.echoTimeMs,
                enabled: editable,
                onChanged: (double v) => widget.controller.updateParams(
                  params.copyWith(echoTimeMs: v),
                ),
              ),
              StudioGoldSlider(
                label: 'Echo Mix',
                subtitle: 'Sidechain ducked',
                valueText: '${(params.echoMix * 100).round()}%',
                value: params.echoMix,
                min: 0.0,
                max: 0.6,
                defaultValue: _defaults.echoMix,
                enabled: editable,
                onChanged: (double v) => widget.controller.updateParams(
                  params.copyWith(echoMix: v),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  static String _fmtDb(double db) {
    final String sign = db > 0.05 ? '+' : '';
    return '$sign${db.toStringAsFixed(1)} dB';
  }
}
