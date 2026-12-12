// 1.50 · A2-25·C — los fromMap de incidencia.dart degradan
// valores no canónicos en vez de lanzar y tumbar la lista.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/modelos/incidencia.dart';

void main() {
  test('TipoIncidencia con activo bool y numéricos como texto', () {
    final t = TipoIncidencia.fromMap({
      'id': 't1',
      'nombre': 'Equipo',
      'activo': true,
      'color': '123',
      'orden': '2',
      'icono': 5,
    });
    expect(t.activo, isTrue);
    expect(t.color, 123);
    expect(t.orden, 2);
    expect(t.icono, isNull);
  });

  test('Incidencia con version textual y textos numéricos', () {
    final i = Incidencia.fromMap({
      'id': 'i1',
      'descripcion': 'Ruido',
      'creada_por': 'Jc',
      'creada_en': '2026-12-01T10:00:00.000',
      'version': '3',
      'tipo_id': 9,
      'detalle': true,
      'asignado_a': 111,
    });
    expect(i.version, 3);
    expect(i.tipoId, isNull);
    expect(i.detalle, isNull);
    expect(i.asignadoA, isNull);
  });

  test('Foto e Historial con storage/valores no textuales', () {
    final f = IncidenciaFoto.fromMap({
      'id': 'f1',
      'incidencia_id': 'i1',
      'local_path': '/x.jpg',
      'storage_path': 42,
      'creado_en': '2026-12-01T10:00:00.000',
    });
    expect(f.storagePath, isNull);
    final h = IncidenciaHistorial.fromMap({
      'id': 'h1',
      'incidencia_id': 'i1',
      'campo': 'estado',
      'valor_anterior': 1,
      'valor_nuevo': false,
      'cambiado_por': 'Jc',
      'cambiado_en': '2026-12-01T10:00:00.000',
    });
    expect(h.valorAnterior, isNull);
    expect(h.valorNuevo, isNull);
  });

  test('valores canónicos intactos', () {
    final t = TipoIncidencia.fromMap(
        {'id': 't1', 'nombre': 'X', 'activo': 1, 'color': 7, 'orden': 1});
    expect(t.activo, isTrue);
    expect(t.color, 7);
    final i = Incidencia.fromMap({
      'id': 'i1',
      'descripcion': 'd',
      'creada_por': 'Jc',
      'creada_en': '2026-12-01T10:00:00.000',
      'version': 2,
      'tipo_id': 't1',
    });
    expect(i.version, 2);
    expect(i.tipoId, 't1');
  });
}
