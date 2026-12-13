// 1.50 A5a-33: normalización UI de estados de conciliación.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/conciliacion.dart';

void main() {
  test('estado en mayúsculas/con espacios se reconoce accionable', () {
    expect(conciliacionAccionable(' PENDIENTE '), isTrue);
    expect(conciliacionAccionable('Problema'), isTrue);
    expect(etiquetaConciliacion(' PENDIENTE'), 'Por comprobar');
  });
  test('estado desconocido no vacío: visible, accionable, etiqueta propia',
      () {
    expect(conciliacionAccionable('en_revision_banco'), isTrue);
    expect(etiquetaConciliacion('en_revision_banco'), 'Estado desconocido');
  });
  test('conocidos no accionables y vacío siguen como antes', () {
    expect(conciliacionAccionable('comprobada'), isFalse);
    expect(conciliacionAccionable('historico'), isFalse);
    expect(conciliacionAccionable(''), isFalse);
    expect(etiquetaConciliacion(''), 'No aplica');
    expect(etiquetaConciliacion('no_aplica'), 'No aplica');
  });
  test('el valor CAS (estadoConciliacion) conserva el crudo', () {
    expect(
        estadoConciliacion(
            {'conciliacion': ' Pendiente ', 'metodo': 'transferencia'}),
        'Pendiente');
  });
}
