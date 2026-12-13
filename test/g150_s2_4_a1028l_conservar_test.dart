// 1.50 S2-4 (A10-28·l): el panel conserva lo ya cargado ante
// un fallo y solo marca vistos con pendientes confirmados.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-28·l · conservación y marca de vistos confirmada', () {
    final src = File('lib/ui/panel_comunidad.dart').readAsStringSync();
    expect(src.contains('if (perfiles != null) _perfiles = perfiles;'), isTrue);
    expect(src.contains('if (reportes != null) _reportes = reportes;'), isTrue);
    expect(src.contains('if (historial != null) _historial = historial;'),
        isTrue);
    expect(src.contains('_marcarReportesVistos(_idsReportesPendientes);'), isTrue);
    expect(src.contains('marcar_vistos_no_persistio'), isTrue);
    expect(src.contains('_perfiles = perfiles ?? const [];'), isFalse);
  });
}
