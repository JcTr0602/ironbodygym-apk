/// PLUS-IMPL-5 (adjudicación de la Extensión del Plus):
/// la mitad de Gestión de la bandeja «Reportes A++»
/// contra el contrato PLUS-IMPL-1 ya desplegado en
/// plus_reportes_listar (campos aditivos por fila):
///  · tipo (nuevo | extension | renovacion) → chip.
///  · activo_hasta / activo_hasta_proyectado → la línea
///    «vigente → resultante» al confirmar.
///  · compras_previas → «Compra #K» del invitado.
///  · alerta_referencia_vencida → el aviso de re-reporte.
///  · vencidos recientes (7 días) → la sección plegada
///    de conciliación, de solo lectura.
/// Todo tolerante: una respuesta anterior al contrato
/// parsea como antes (sin tipo derivado de la nada: el
/// tipo efectivo se deriva de la vigencia).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/plus_reportes.dart';

Map<String, dynamic> _fila({
  String id = '7',
  String? tipo,
  String? activoHasta,
  String? activoHastaProyectado,
  int? comprasPrevias,
  bool? alertaVencida,
}) =>
    {
      'reporte_id': int.parse(id),
      'invitado_id': 'inv-1',
      'nombre': 'Ana',
      'telefono': '51234567',
      'monto_cup': 3000,
      'referencia': 'REF-1',
      'banco': 'BANDEC',
      'movil_origen': '58191577',
      'meses': 3,
      'creado_en': '2026-11-25T10:00:00Z',
      if (tipo != null) 'tipo': tipo,
      if (activoHasta != null) 'activo_hasta': activoHasta,
      if (activoHastaProyectado != null)
        'activo_hasta_proyectado': activoHastaProyectado,
      if (comprasPrevias != null) 'compras_previas': comprasPrevias,
      if (alertaVencida != null)
        'alerta_referencia_vencida': alertaVencida,
    };

void main() {
  group('PLUS-IMPL-5 · parseo del contrato nuevo', () {
    test('la fila de extensión trae tipo, vigencias, '
        'compras previas y alerta de vencida', () {
      final r = ReportePlus.fromJson(_fila(
        tipo: 'extension',
        activoHasta: '2026-12-20T00:00:00Z',
        activoHastaProyectado: '2027-03-20T00:00:00Z',
        comprasPrevias: 2,
        alertaVencida: true,
      ))!;
      expect(r.tipo, 'extension');
      expect(r.activoHasta, isNotNull);
      expect(r.activoHastaProyectado, isNotNull);
      expect(r.comprasPrevias, 2);
      expect(r.numeroCompra, 3);
      expect(r.alertaReferenciaVencida, isTrue);
      expect(rotuloTipoReportePlus(r.tipo!), 'EXTENSIÓN');
    });

    test('sin los campos nuevos (respuesta vieja): '
        'defectos seguros', () {
      final r = ReportePlus.fromJson(_fila())!;
      expect(r.tipo, isNull);
      expect(r.activoHasta, isNull);
      expect(r.activoHastaProyectado, isNull);
      expect(r.comprasPrevias, 0);
      expect(r.numeroCompra, 1);
      expect(r.alertaReferenciaVencida, isFalse);
    });

    test('los rótulos del chip por tipo', () {
      expect(rotuloTipoReportePlus('nuevo'), 'COMPRA NUEVA');
      expect(rotuloTipoReportePlus('extension'), 'EXTENSIÓN');
      expect(rotuloTipoReportePlus('renovacion'), 'RENOVACIÓN');
    });
  });

  group('PLUS-IMPL-5 · tipoEfectivo sin tipo del servidor',
      () {
    final ahora = DateTime(2026, 11, 26, 12);

    test('sin vigencia → nuevo', () {
      final r = ReportePlus.fromJson(_fila())!;
      expect(r.tipoEfectivo(ahora), 'nuevo');
    });

    test('vigencia viva → extensión; vencida → renovación',
        () {
      final viva = ReportePlus.fromJson(
          _fila(activoHasta: '2026-12-20T00:00:00Z'))!;
      expect(viva.tipoEfectivo(ahora), 'extension');
      final muerta = ReportePlus.fromJson(
          _fila(activoHasta: '2026-11-01T00:00:00Z'))!;
      expect(muerta.tipoEfectivo(ahora), 'renovacion');
    });

    test('el tipo del servidor MANDA sobre la derivación',
        () {
      final r = ReportePlus.fromJson(_fila(
        tipo: 'renovacion',
        activoHasta: '2026-12-20T00:00:00Z',
      ))!;
      expect(r.tipoEfectivo(ahora), 'renovacion');
    });
  });

  group('PLUS-IMPL-5 · vencidos recientes (7 días)', () {
    ReportePlus vencido(String id, {String? resueltoEn}) =>
        ReportePlus(
          id: id,
          invitadoId: 'inv-1',
          nombre: 'Ana',
          telefono: '',
          monto: 1000,
          referencia: 'REF-$id',
          banco: '',
          movilOrigen: '',
          meses: 1,
          creadoEn: DateTime(2026, 11, 1, 10),
          resueltoEn: resueltoEn == null
              ? null
              : DateTime.parse(resueltoEn),
        );

    test('recorta a 7 días por el instante de '
        'vencimiento y ordena del más reciente al más '
        'viejo', () {
      final ahora = DateTime(2026, 11, 26, 12);
      final recientes = vencidosRecientesPlus([
        vencido('1', resueltoEn: '2026-11-25T10:00:00'),
        vencido('2', resueltoEn: '2026-11-20T10:00:00'),
        // 8 días: fuera.
        vencido('3', resueltoEn: '2026-11-18T10:00:00'),
      ], ahora);
      expect(recientes.map((r) => r.id).toList(), ['1', '2']);
    });

    test('sin resueltoEn, el vencimiento es creadoEn + '
        '24 h (la ventana que lo cerró)', () {
      final ahora = DateTime(2026, 11, 26, 12);
      // Creado hace 2 días → venció hace 1: dentro.
      final dentro = ReportePlus(
        id: '9',
        invitadoId: 'inv-1',
        nombre: 'Ana',
        telefono: '',
        monto: 1000,
        referencia: 'REF-9',
        banco: '',
        movilOrigen: '',
        meses: 1,
        creadoEn: ahora.subtract(const Duration(days: 2)),
      );
      expect(vencidosRecientesPlus([dentro], ahora), hasLength(1));
      // Creado hace 9 días → venció hace 8: fuera.
      final fuera = ReportePlus(
        id: '10',
        invitadoId: 'inv-1',
        nombre: 'Ana',
        telefono: '',
        monto: 1000,
        referencia: 'REF-10',
        banco: '',
        movilOrigen: '',
        meses: 1,
        creadoEn: ahora.subtract(const Duration(days: 9)),
      );
      expect(vencidosRecientesPlus([fuera], ahora), isEmpty);
    });
  });

  group('PLUS-IMPL-5 · el servicio pide los vencidos por '
      'su estado', () {
    test('vencidos() llama a la RPC con p_estado '
        'vencido y parsea la lista', () async {
      String? rpcNombre;
      Map<String, dynamic>? rpcParams;
      final svc = PlusReportesService(rpc: (nombre, params) async {
        rpcNombre = nombre;
        rpcParams = params;
        return [
          _fila(id: '11'),
          _fila(id: '12'),
        ];
      });
      final lista = await svc.vencidos();
      expect(rpcNombre, kRpcListarReportesPlus);
      expect(rpcParams?['p_estado'], 'vencido');
      expect(lista.map((r) => r.id).toList(), ['11', '12']);
    });
  });
}
