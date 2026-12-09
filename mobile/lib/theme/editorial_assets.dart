import 'package:flutter/material.dart';

/// Curated editorial studio visual assets illustrating ENvoice's audio domains.
///
/// Bundled under `mobile/assets/editorial/` and declared in `pubspec.yaml`.
enum EditorialAsset {
  stageCondenser(
    assetPath: 'assets/editorial/stage_condenser.jpg',
    caption: '48 kHz Large-Diaphragm Vocal Stage',
    fallbackIcon: Icons.mic_none_rounded,
  ),
  toneEqConsole(
    assetPath: 'assets/editorial/tone_eq_console.jpg',
    caption: 'Precision Analog Mastering EQ',
    fallbackIcon: Icons.equalizer_rounded,
  ),
  dynamicsTubeComp(
    assetPath: 'assets/editorial/dynamics_tube_comp.jpg',
    caption: 'Optical Tube Dynamics & De-Esser',
    fallbackIcon: Icons.compress_rounded,
  ),
  spaceAcousticHall(
    assetPath: 'assets/editorial/space_acoustic_hall.jpg',
    caption: 'Wood-Paneled Acoustic Chamber',
    fallbackIcon: Icons.spatial_audio_off_rounded,
  ),
  aiBroadcastMaster(
    assetPath: 'assets/editorial/ai_broadcast_master.jpg',
    caption: 'Broadcast Mastering & AI Restoration Desk',
    fallbackIcon: Icons.auto_awesome_rounded,
  );

  const EditorialAsset({
    required this.assetPath,
    required this.caption,
    required this.fallbackIcon,
  });

  final String assetPath;
  final String caption;
  final IconData fallbackIcon;
}
