/// G41 (AUD-CONFIRMACIONES A2): arrancar el FGS también
/// desde el encolado crítico. El gancho
/// `onArrancarSegundoPlano` solo se invocaba al inicio de
/// push(), y el flujo de cobro no llama a push() al
/// encolar: el único drenador de fondo (tick de 5 s) nacía
/// tarde o nunca para la op de cobro retenida.
///
/// Contrato de SyncEngine.arrancarSegundoPlanoSiToca:
/// misma forma que el disparo de push() — sin esperar,
/// error consumido, no-op sin gancho registrado. El gancho
/// real (iniciarSubidaFotosForeground) decide por su
/// cuenta: primer plano, debounce y trabajo reclamable.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/sync.dart';

void main() {
  group('A2 · arrancarSegundoPlanoSiToca', () {
    tearDown(() {
      SyncEngine.instance.onArrancarSegundoPlano = null;
    });

    test('sin gancho registrado es un no-op', () {
      SyncEngine.instance.onArrancarSegundoPlano = null;
      // No lanza: el flujo de cobro lo llama siempre.
      SyncEngine.instance.arrancarSegundoPlanoSiToca();
    });

    test('invoca el gancho registrado', () async {
      var invocaciones = 0;
      SyncEngine.instance.onArrancarSegundoPlano = () async {
        invocaciones++;
      };
      SyncEngine.instance.arrancarSegundoPlanoSiToca();
      // La invocación va en un microtask (unawaited): se
      // deja correr el bucle de eventos.
      await Future<void>.delayed(Duration.zero);
      expect(invocaciones, 1);
    });

    test('un gancho que lanza no propaga el error', () async {
      SyncEngine.instance.onArrancarSegundoPlano = () async {
        throw StateError('arranque imposible');
      };
      SyncEngine.instance.arrancarSegundoPlanoSiToca();
      await Future<void>.delayed(Duration.zero);
      // Llegar aquí sin error no manejado es la aserción.
    });
  });
}
