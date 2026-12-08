import 'dart:async';
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:logging/logging.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';
import 'package:path/path.dart' as p;

/// Dart Build Hook for Atelier Voice (`libatelier_dsp.so`).
///
/// Automatically compiles the C++20 DSP + Oboe 1.11.2 live audio engine during
/// `flutter build apk` using Android NDK r29 Clang with:
///   - Static C++ runtime linking (`c++_static`, avoiding libc++_shared.so issues).
///   - Strict 16 KB ELF page alignment (`-Wl,-z,max-page-size=16384`).
///   - Hidden default visibility so only `ATELIER_API` C ABI symbols are exported.
///   - Automatic inclusion of Oboe 1.11.2 sources from `native/third_party/oboe`
///     when building for Android (`ATELIER_HAS_OBOE=1`, linked with `log` & `OpenSLES`).
Future<void> main(List<String> args) async {
  await build(args, (BuildInput input, BuildOutputBuilder output) async {
    if (!input.config.buildCodeAssets) {
      return;
    }

    final OS targetOS = input.config.code.targetOS;
    final bool isAndroid = targetOS == OS.android;
    final bool isWindows = targetOS == OS.windows;

    final String packageDir = input.packageRoot.toFilePath();
    final List<String> sources = <String>[
      'native/src/atelier_dsp_core.cpp',
      'native/src/dsp_wav_offline.cpp',
      'native/src/oboe_audio_engine.cpp',
    ];
    final List<String> includes = <String>[
      'native/include',
    ];
    final Map<String, String?> defines = <String, String?>{
      'ATELIER_BUILDING_DLL': '1',
      if (isAndroid) 'ATELIER_PLATFORM_ANDROID': '1',
    };
    final List<String> libraries = <String>[
      if (isAndroid) 'log',
    ];

    // On Android, bundle Google Oboe 1.11.2 directly into libatelier_dsp.so (16 KB aligned)
    final Directory oboeSrcDir = Directory(
      p.join(packageDir, 'native', 'third_party', 'oboe', 'src'),
    );
    final File oboeHeader = File(
      p.join(packageDir, 'native', 'third_party', 'oboe', 'include', 'oboe', 'Oboe.h'),
    );
    final bool hasOboe = isAndroid && oboeHeader.existsSync() && oboeSrcDir.existsSync();

    if (hasOboe) {
      final List<String> oboeSources = oboeSrcDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((File f) => f.path.endsWith('.cpp'))
          .map((File f) => p.relative(f.path, from: packageDir).replaceAll(r'\', '/'))
          .toList()
        ..sort();

      sources.addAll(oboeSources);
      includes.addAll(const <String>[
        'native/third_party/oboe/include',
        'native/third_party/oboe/src',
      ]);
      defines['ATELIER_HAS_OBOE'] = '1';
      defines['OBOE_ENABLE_LOGGING'] = '0';
      libraries.add('OpenSLES');
    }

    final CBuilder cBuilder = CBuilder.library(
      name: 'atelier_dsp',
      assetName: 'ffi/dsp_bindings.dart',
      language: Language.cpp,
      std: 'c++20',
      cppLinkStdLib: isAndroid ? 'c++_static' : null,
      sources: sources,
      includes: includes,
      defines: defines,
      flags: <String>[
        if (!isWindows) ...<String>[
          '-O3',
          '-fvisibility=hidden',
          '-fvisibility-inlines-hidden',
          '-fno-exceptions',
          '-fno-rtti',
          '-Wno-unused-parameter',
        ],
        if (isAndroid) ...<String>[
          '-Wl,-z,max-page-size=16384',
          '-Wl,-z,common-page-size=16384',
        ],
      ],
      libraries: libraries,
    );

    final Logger logger = Logger('atelier_dsp_hook')..level = Level.INFO;
    final StreamSubscription<LogRecord> logSub = logger.onRecord.listen(
      (LogRecord record) {
        // Captured by Dart hooks_runner into .dart_tool/hooks_runner logs.
        // ignore: avoid_print
        print('[${record.level.name}] ${record.message}');
      },
    );

    try {
      await cBuilder.run(
        input: input,
        output: output,
        logger: logger,
      );
    } finally {
      await logSub.cancel();
    }

    // Explicitly register header dependencies for incremental cache invalidation.
    output.dependencies.addAll(<Uri>[
      input.packageRoot.resolve('native/include/atelier_dsp.h'),
      input.packageRoot.resolve('native/include/dsp_biquad.hpp'),
      input.packageRoot.resolve('native/include/dsp_stages_1_to_6.hpp'),
      input.packageRoot.resolve('native/include/dsp_stage7_space.hpp'),
      input.packageRoot.resolve('native/include/dsp_stage8_limiter_lufs.hpp'),
      input.packageRoot.resolve('native/include/dsp_wav_io.hpp'),
      input.packageRoot.resolve('native/include/dsp_spsc_ring.hpp'),
    ]);
  });
}
