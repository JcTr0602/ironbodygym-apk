// Gestión 1.46 · La bandeja «Planes pedidos» tras la
// adjudicación del sistema de planes:
// - G146-04 (S-07): el borrador descartado vuelve a
//   ofrecer «Realizar con IA».
// - G146-09 (S-13): los botones de IA solo se pintan
//   con el permiso verificado (sonda inyectada); el
//   estado se sigue leyendo sin permiso.
// - G146-07 (S-11): el aviso fallido pinta su línea y
//   «Reenviar aviso» llama a plan_ia_aviso_reenviar.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/planes_solicitudes.dart';
import 'package:ironbody_gym/ui/planes_pendientes.dart';

Map<String, dynamic> _fila(Map<String, dynamic> extra) => {
      'id': 63,
      'cliente_id': 207,
      'invitado_id': null,
      'nombre': 'Angélica Ruiz Hernández',
      'tipo': 'nuevo',
      'objetivo': 'Definición',
      'creado_en': '2026-12-05T10:00:00+00:00',
      ...extra,
    };

/// Servicio con la lista fija y el registro de las
/// demás llamadas (para verificar el reenvío).
({PlanesSolicitudesService svc, List<String> llamadas}) _svc(
    List<Map<String, dynamic>> filas) {
  final llamadas = <String>[];
  final svc = PlanesSolicitudesService(rpc: (nombre, params) async {
    if (nombre == 'plan_solicitudes_pendientes_listar') {
      return filas;
    }
    llamadas.add(nombre);
    return {'ok': true};
  });
  return (svc: svc, llamadas: llamadas);
}

Future<void> _montar(
  WidgetTester tester,
  PlanesSolicitudesService svc, {
  bool Function()? puedeEditarIa,
}) async {
  await tester.pumpWidget(MaterialApp(
    home: PlanesPendientesScreen(
      servicio: svc,
      puedeEditarIa: puedeEditarIa,
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('G146-04: el descartado ofrece volver a '
      'encargar', (tester) async {
    final s = _svc([
      _fila({'ia_estado': 'descartado'}),
    ]);
    await _montar(tester, s.svc, puedeEditarIa: () => true);
    expect(find.textContaining('Borrador descartado'),
        findsOneWidget);
    expect(find.text('Realizar con IA'), findsOneWidget);
  });

  testWidgets('G146-04: sin borrador y con permiso, el '
      'botón de encargo sigue', (tester) async {
    final s = _svc([_fila({})]);
    await _montar(tester, s.svc, puedeEditarIa: () => true);
    expect(find.text('Realizar con IA'), findsOneWidget);
  });

  testWidgets('G146-09: sin permiso no hay botones de '
      'IA, pero el estado se lee', (tester) async {
    final s = _svc([
      _fila({'ia_estado': 'fallo', 'ia_error': 'Faltan datos'}),
      _fila({'ia_estado': 'descartado', 'id': 64}),
    ]);
    await _montar(tester, s.svc, puedeEditarIa: () => false);
    expect(find.text('Realizar con IA'), findsNothing);
    expect(find.text('Reintentar'), findsNothing);
    expect(find.textContaining('La IA no pudo armarlo'),
        findsOneWidget);
    expect(find.textContaining('Borrador descartado'),
        findsOneWidget);
  });

  testWidgets('G146-07: el aviso fallido pinta su '
      'línea y «Reenviar aviso» llama a la RPC',
      (tester) async {
    final s = _svc([
      _fila({'ia_estado': 'aprobado', 'aviso_estado': 'fallido'}),
    ]);
    await _montar(tester, s.svc, puedeEditarIa: () => true);
    expect(find.textContaining('El aviso de WhatsApp al '
        'aprobar falló'), findsOneWidget);
    await tester.tap(find.text('Reenviar aviso'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(s.llamadas, ['plan_ia_aviso_reenviar']);
  });

  testWidgets('G146-07: sin aviso fallido no hay '
      'botón de reenvío', (tester) async {
    final s = _svc([
      _fila({'ia_estado': 'aprobado', 'aviso_estado': 'enviado'}),
    ]);
    await _montar(tester, s.svc, puedeEditarIa: () => true);
    expect(find.text('Reenviar aviso'), findsNothing);
  });
}
