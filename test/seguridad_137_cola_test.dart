/// 1.37 · Frente de seguridad — cola de fotos.
///
/// 137-17 (ADJ-11 §2.2): el filtro de fotos de clientes
/// protegidos para el rol no-dueño fallaba ABIERTO: si la
/// consulta de protegidos lanzaba, el catch vacío dejaba
/// la lista solo con el filtro de autor y la miniatura
/// de un protegido se enseñaba a su propio autor. La
/// decisión vive en la función pura
/// `filtrarFotosProtegidos` y aquí se fija su contrato:
/// consulta caída (null) → ninguna foto; conjunto → los
/// protegidos fuera (id entero o en texto); conjunto
/// vacío → todo queda.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/cola.dart';

Map<String, dynamic> _foto(Object? clienteId) =>
    <String, dynamic>{'cliente_id': clienteId, 'ruta': 'x.jpg'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('137-17 · filtrarFotosProtegidos', () {
    test('consulta caída (null): no se enseña ninguna foto', () {
      final fotos = [_foto(1), _foto(2), _foto(3)];
      expect(filtrarFotosProtegidos(fotos, null), isEmpty,
          reason: 'fail-closed: sin conjunto de protegidos '
              'no pasa ni una');
    });

    test('con conjunto: los protegidos quedan fuera', () {
      final fotos = [_foto(1), _foto(2), _foto(3)];
      final r = filtrarFotosProtegidos(fotos, {2});
      expect(r.map((f) => f['cliente_id']), [1, 3]);
    });

    test('el id en texto también se filtra', () {
      final fotos = [_foto('2'), _foto('7')];
      final r = filtrarFotosProtegidos(fotos, {2});
      expect(r.map((f) => f['cliente_id']), ['7'],
          reason: 'cliente_id guardado como texto no puede '
              'colar a un protegido');
    });

    test('conjunto vacío: todo queda', () {
      final fotos = [_foto(1), _foto(2)];
      expect(filtrarFotosProtegidos(fotos, <int>{}), hasLength(2));
    });

    test('sin cliente_id reconocible: la foto queda', () {
      final fotos = [_foto(null), _foto('abc')];
      expect(filtrarFotosProtegidos(fotos, {2}), hasLength(2),
          reason: 'sin id no se puede afirmar que sea de '
              'un protegido; el filtro de autor ya mandó');
    });
  });
}
