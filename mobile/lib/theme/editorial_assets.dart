import 'package:flutter/material.dart';

/// Technical domain icons for Dark Engineering Studio (zero decorative photos).
enum EditorialAsset {
  stageCondenser(Icons.mic_none_rounded),
  toneEqConsole(Icons.equalizer_rounded),
  dynamicsTubeComp(Icons.tune_rounded),
  spaceAcousticHall(Icons.spatial_audio_off_rounded),
  aiBroadcastMaster(Icons.graphic_eq_rounded);

  const EditorialAsset(this.fallbackIcon);

  final IconData fallbackIcon;
}
