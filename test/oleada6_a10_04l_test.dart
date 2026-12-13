/// OLEADA 6 · A10-04·l — convertidosDesdeServidorPaginado
/// pide al servidor SOLO los convertidos
/// (`filtro: 'convertidos'`) en vez de paginar el universo
/// entero de invitados y filtrar en el teléfono.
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
  test('A10-04·l · la RPC recibe filtro convertidos y el mapa es el mismo',
      () async {
    final universo = [
      for (var i = 0; i < 1200; i++) _fila(i, convertido: i % 300 == 0),
    ];
    final filtrosPedidos = <Object?>[];
    var filasServidas = 0;
    final svc = InvitadosService(rpc: (nombre, params) async {
      expect(nombre, 'invitados_listar');
      filtrosPedidos.add(params?['p_filtro']);
      final limite = params?['p_limite'] as int? ?? 500;
      final desde = params?['p_desde'] as int? ?? 0;
      // El servidor aplica el filtro ANTES de paginar.
      final convertidos = universo
          .where((f) => f['estado'] == 'convertido')
          .toList();
      final fin = (desde + limite) > convertidos.length
          ? convertidos.length
          : desde + limite;
      final pagina = convertidos.sublist(desde, fin);
      filasServidas += pagina.length;
      return {'invitados': pagina};
    });

    final mapa = await convertidosDesdeServidorPaginado(svc);

    expect(filtrosPedidos, isNotEmpty);
    expect(filtrosPedidos.every((f) => f == 'convertidos'), isTrue,
        reason: 'ninguna página se pide con filtro «todos»');
    expect(mapa.keys.toSet(),
        {'inv-0', 'inv-300', 'inv-600', 'inv-900'});
    expect(mapa.values.every((v) => v == 77), isTrue);
    expect(filasServidas, 4,
        reason: 'solo viajan los 4 convertidos, no los 1200 invitados');
  });
}
