library;

import 'package:flutter/material.dart';

import 'geometry/geometry_engine.dart';
import 'ui/oy_theme.dart';

export 'editor/oy_designer_screen.dart'
    show
        DesignListChangedHandler,
        FileExportHandler,
        FilePickHandler,
        ImagePickHandler,
        MaterialListChangedHandler,
        OyDesignerScreen,
        PrescriptionChangedHandler;
export 'model/design_models.dart';
export 'model/design_project.dart';
export 'model/insole_outline_spline.dart';
export 'model/insole_templates.dart';
export 'model/material_library.dart';
export 'model/prescription_input.dart';

/// Sole public entrypoint for host Flutter applications embedding OY Designer.
abstract final class OyDesigner {
  static Future<void> ensureInitialized() => GeometryEngine.ensureInitialized();

  static ThemeData lightTheme() => OyTheme.light();

  /// Alias retained for drop-in backwards compatibility; returns the clean OY clinical theme.
  static ThemeData darkTheme() => OyTheme.light();
}
