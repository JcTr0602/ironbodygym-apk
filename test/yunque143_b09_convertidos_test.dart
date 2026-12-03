/// YUNQUE 1.42 → 1.43 · B-09: la marca de convertido de la
/// bandeja se derivaba de UNA página de 500 invitados sin
/// paginar (`listar(filtro: 'todos', limite: 500)`): con
/// más de 500 invitados, un convertido fuera de la página
/// no se marcaba «Ya es cliente», el botón volvía a ser el
/// «Confirmar» primario y la confirmación rebotaba en el
/// servidor como INVITADO_YA_CLIENTE.
///
/// Corrección: la derivación pagina hasta agotar, como
/// hace pendientes() — con deduplicación por id y guarda
/// de progreso. La falsación del carril B: un convertido
/// en la posición 501 (segunda página) SÍ queda marcado.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/invitados.dart';
import 'package:ironbody_gym/ui/reportes_plus.dart';

Map<String, dynamic> _fila(int n, {bool convertido = false}) => {
      'id': 'inv-$n',
      'nombre': 'Invitado $n',
      'telefono': '58190000',
      'estado': convertido ? 'convertido' : 'activo',
      'creado_en': '2026-11-20T10:00:00',
      'caduca_en': '2026-12-15T10:00:00',
      'dias_restantes': 24,
      if (convertido) 'cliente_id': 77,
    };

void main() {
  group('B-09 · convertidos paginando hasta agotar', () {
    test('el convertido nº 501 (segunda página) queda marcado',
        () async {
      final todas = [
        for (var i = 0; i < 501; i++) _fila(i, convertido: i == 500),
      ];
      var llamadas = 0;
      final svc = InvitadosService(rpc: (nombre, params) async {
        expect(nombre, 'invitados_listar');
        llamadas++;
        final limite = params?['p_limite'] as int? ?? 500;
        final desde = params?['p_desde'] as int? ?? 0;
        final fin =
            (desde + limite) > todas.length ? todas.length : desde + limite;
        return {'invitados': todas.sublist(desde, fin)};
      });

      final convertidos = await convertidosDesdeServidorPaginado(svc);

      expect(convertidos, {'inv-500': 77},
          reason: 'la marca llega también más allá de la '
              'primera página de 500');
      expect(llamadas, 2,
          reason: 'se pidieron las dos páginas y se paró al '
              'agotar (página corta)');
    });

    test('universo de una página: una sola llamada', () async {
      var llamadas = 0;
      final svc = InvitadosService(rpc: (nombre, params) async {
        llamadas++;
        return {
          'invitados': [_fila(1), _fila(2, convertido: true)],
        };
      });

      final convertidos = await convertidosDesdeServidorPaginado(svc);

      expect(convertidos, {'inv-2': 77});
      expect(llamadas, 1);
    });

    test('sin convertidos: mapa vacío, sin bucle infinito '
        'con páginas llenas repetidas', () async {
      // El servidor devuelve siempre la misma página llena
      // (offset patológico): la guarda de progreso corta.
      final pagina = [for (var i = 0; i < 500; i++) _fila(i)];
      final svc = InvitadosService(rpc: (nombre, params) async {
        return {'invitados': pagina};
      });

      final convertidos = await convertidosDesdeServidorPaginado(svc);

      expect(convertidos, isEmpty);
    });
  });
}
