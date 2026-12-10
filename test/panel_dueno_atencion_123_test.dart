import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/plus_reportes.dart';
import 'package:ironbody_gym/ui/panel_dueno_atencion.dart';
import 'package:ironbody_gym/ui/panel_dueno_swr.dart';

/// 1.23 (B3 Paso 2): el bloque de atención del Panel del dueño
/// como función pura — orden canónico, textos y la regla de
/// «primario» se prueban sin montar la pantalla.
///
/// 1.40 (conversión automática): la bandeja de solicitudes de
/// inscripción de invitados murió (inscribir ya enlaza la
/// cuenta solo); las pruebas de la disciplina SWR (sin cargar /
/// vacío sin revalidar) se conservan sobre la bandeja de
/// reportes Plus, que sigue viva.
void main() {
  final sello = DateTime(2026, 11, 3, 9, 41);

  ReportePlus rep(String nombre) => ReportePlus(
        id: '1',
        invitadoId: 'i1',
        nombre: nombre,
        telefono: '55555555',
        monto: 1000,
        referencia: 'REF1',
        banco: 'BANDEC',
        movilOrigen: '55555555',
        creadoEn: DateTime(2026, 11, 3, 8, 0),
      );

  FotoAtencion foto({
    BandejaSwr<ReportePlus>? reportes,
    List<Map<String, dynamic>> reservas = const [],
    Map<String, String> nombreSupl = const {},
    List<Map<String, dynamic>> pend = const [],
    List<String> ayer = const [],
    List<String> hoy = const [],
    int incidencias = 0,
    String? syncError,
    List<Map<String, dynamic>> stock = const [],
  }) {
    final reps = reportes ?? (BandejaSwr<ReportePlus>()..exito(const [], sello));
    return FotoAtencion(
      reportes: reps,
      reservasSolicitadas: reservas,
      nombreSupl: nombreSupl,
      pendienteEntrenadores: pend,
      sinReporteAyer: ayer,
      sinReporteHoy: hoy,
      incidenciasPend: incidencias,
      syncError: syncError,
      stockCritico: stock,
    );
  }

  test('foto vacía con éxitos sellados: sin filas (todo en orden)', () {
    expect(pendientesAtencion(foto()), isEmpty);
  });

  test('fallo sin caché: fila «sin cargar» con reintento, no vacío honesto',
      () {
    final reps = BandejaSwr<ReportePlus>()..fallo();
    final filas = pendientesAtencion(foto(reportes: reps));
    expect(filas, hasLength(1));
    expect(filas.single.destino, DestinoAtencion.reintentarReportes);
    expect(filas.single.titulo, 'Reportes App Plus sin cargar');
    // F2E-31: siendo la única fila, es la primera del
    // orden por gravedad y lleva el primario.
    expect(filas.single.primario, isTrue);
  });

  test('vacío confirmado sin revalidar: fila con la nota de '
      'frescura con día', () {
    final reps = BandejaSwr<ReportePlus>()
      ..exito(const [], sello)
      ..fallo();
    final filas = pendientesAtencion(foto(reportes: reps));
    expect(filas, hasLength(1));
    expect(filas.single.titulo, 'Reportes App Plus sin revalidar');
    expect(filas.single.detalle,
        contains('Sin conexión · datos del 3/11 a las 9:41 AM'));
    // F2E-31: misma gravedad que «sin cargar» (0) y, sola
    // en la lista, también el primario.
    expect(filas.single.gravedad, 0);
    expect(filas.single.primario, isTrue);
  });

  test('reservas: primario cuando es la primera fila con datos', () {
    final filas = pendientesAtencion(foto(reservas: [
      {'suplemento_id': 5, 'cantidad': 2, 'expira_en': null},
    ], nombreSupl: {
      '5': 'Proteína X'
    }));
    expect(filas, hasLength(1));
    expect(filas.single.destino, DestinoAtencion.reservas);
    expect(filas.single.primario, isTrue);
    expect(filas.single.detalle,
        'Proteína X ×2 · Solicitud de 24 h · se paga al recoger');
  });

  test('efectivo: detalle con 2 entrenadores y elipsis con 3', () {
    final dos = pendientesAtencion(foto(pend: [
      {'nombre': 'Duany', 'total': 500.0},
      {'nombre': 'Gabriel', 'total': 300.0},
    ]));
    expect(dos.single.destino, DestinoAtencion.arqueo);
    expect(dos.single.detalle, isNot(contains('…')));
    final tres = pendientesAtencion(foto(pend: [
      {'nombre': 'Duany', 'total': 500.0},
      {'nombre': 'Gabriel', 'total': 300.0},
      {'nombre': 'Otro', 'total': 100.0},
    ]));
    expect(tres.single.detalle, contains('· …'));
  });

  test('orden por gravedad completo con todo presente (1.25 T35)', () {
    final reps = BandejaSwr<ReportePlus>()..exito([rep('Luis')], sello);
    final filas = pendientesAtencion(foto(
      reportes: reps,
      reservas: [
        {'suplemento_id': 5, 'cantidad': 1, 'expira_en': null}
      ],
      pend: [
        {'nombre': 'Duany', 'total': 500.0}
      ],
      ayer: ['mañana'],
      hoy: ['tarde'],
      incidencias: 2,
      syncError: 'SocketException: sin red',
      stock: [
        {'nombre': 'Creatina', 'stock': 1}
      ],
    ));
    // 1.25 T35: los bloqueantes de sync (incidencias y error)
    // van PRIMERO; luego decisiones/dinero en su orden de
    // construcción; el stock (aviso) cierra. Antes este mismo
    // foto dejaba incidencias y error tras el pliegue de 5.
    expect(
      filas.map((f) => f.destino).toList(),
      [
        DestinoAtencion.incidencias,
        DestinoAtencion.diagnostico,
        DestinoAtencion.reservas,
        DestinoAtencion.reportes,
        DestinoAtencion.arqueo,
        DestinoAtencion.cierre,
        DestinoAtencion.cierre,
        DestinoAtencion.suplementos,
      ],
    );
    // Un solo primario en toda la lista: F2E-31 — el
    // primario sigue a la GRAVEDAD: es la primera fila del
    // orden final (el bloqueante), no una fija de
    // construcción (antes lo conservaba Reservas aunque
    // quedara bajo filas de gravedad 0).
    expect(filas.where((f) => f.primario).length, 1);
    expect(filas[0].primario, isTrue);
    expect(filas[2].primario, isFalse);
    expect(filas[6].titulo, 'Sin reporte de caja');
    expect(filas[0].titulo, '2 incidencias de sync por revisar');
    expect(filas[0].gravedad, 0);
    // 1.25 T97: la escala se completa (2 = vence hoy) y el
    // stock crítico baja a informativo (3).
    expect(filas[7].gravedad, 3);
  });

  test('T35: sin cargar (bloqueante) salta delante de las decisiones', () {
    // Un «sin cargar» del Plus con reservas presentes: el
    // bloqueante manda y, por F2E-31, también se queda el
    // primario (sigue a la gravedad).
    final reps = BandejaSwr<ReportePlus>()..fallo();
    final filas = pendientesAtencion(foto(
      reportes: reps,
      reservas: [
        {'suplemento_id': 5, 'cantidad': 1, 'expira_en': null}
      ],
    ));
    expect(filas.first.destino, DestinoAtencion.reintentarReportes);
    expect(filas.first.gravedad, 0);
    expect(filas[1].destino, DestinoAtencion.reservas);
    expect(filas.first.primario, isTrue);
    expect(filas[1].primario, isFalse);
  });

  test('reportes en caché con fallo: la fila queda y dice '
      'su frescura con día', () {
    final reps = BandejaSwr<ReportePlus>()
      ..exito([rep('Luis')], sello)
      ..fallo();
    final filas = pendientesAtencion(foto(reportes: reps));
    expect(filas, hasLength(1));
    expect(filas.single.destino, DestinoAtencion.reportes);
    expect(filas.single.detalle,
        contains('Sin conexión · datos del 3/11 a las 9:41 AM'));
  });
}
