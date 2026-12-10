// P-GES-67: fase cerrada del anuncio con palabra y
// alcance con denominador.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/anuncios_admin.dart';

AnuncioAdmin anuncio({
  bool activo = true,
  String? desde,
  String? hasta,
}) {
  return AnuncioAdmin(
    id: 1,
    titulo: 'T',
    cuerpoMd: 'cuerpo',
    audiencia: 'todos',
    clienteIds: const [],
    activo: activo,
    descartable: true,
    desde: desde,
    hasta: hasta,
    creadoEn: '2026-01-01T00:00:00Z',
    actualizadoEn: '2026-01-01T00:00:00Z',
  );
}

void main() {
  final ahora = DateTime.utc(2026, 6, 15, 12);

  group('P-GES-67 faseDeAnuncio', () {
    test('visible → fase visible con su palabra', () {
      final f = faseDeAnuncio(anuncio(), ahora);
      expect(f, FaseAnuncio.visible);
      expect(f.palabra, 'Visible ahora');
    });

    test('inactivo → retirado', () {
      expect(faseDeAnuncio(anuncio(activo: false), ahora),
          FaseAnuncio.retirado);
    });

    test('ventana futura → programado', () {
      expect(
          faseDeAnuncio(anuncio(desde: '2026-06-16T00:00:00Z'), ahora),
          FaseAnuncio.programado);
    });

    test('ventana pasada → expirado', () {
      expect(
          faseDeAnuncio(anuncio(hasta: '2026-06-14T00:00:00Z'), ahora),
          FaseAnuncio.expirado);
    });

    test('toda fase tiene palabra no vacía', () {
      for (final f in FaseAnuncio.values) {
        expect(f.palabra.trim(), isNotEmpty);
      }
    });
  });

  group('P-GES-67 alcance con denominador', () {
    test('parseAlcanceAnuncio lee el total de cada grupo', () {
      final a = parseAlcanceAnuncio({
        'clientes': {'verian': 30, 'total': 120, 'fuera_sin_version': 5},
        'invitados': {'verian': 10, 'total': 40},
      });
      expect(a, isNotNull);
      expect(a!.clientes, 30);
      expect(a.totalClientes, 120);
      expect(a.totalInvitados, 40);
      expect(a.sinVersion, 5);
    });

    test('sin total en el payload, el denominador queda en 0', () {
      final a = parseAlcanceAnuncio({
        'clientes': {'verian': 3},
      });
      expect(a!.totalClientes, 0);
      expect(AlcanceAnuncio.conDenominador(3, 0), '3');
      expect(AlcanceAnuncio.conDenominador(3, 10), '3 de 10');
    });
  });
}
