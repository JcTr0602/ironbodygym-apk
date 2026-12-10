import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/invitados.dart';

InvitadosService svcCon(
        Future<dynamic> Function(String, Map<String, dynamic>?)
            rpc) =>
    InvitadosService(rpc: rpc);

void main() {
  group('F1E-02 lote: p_ids deduplicados', () {
    test('accionLote envía cada id una sola vez', () async {
      Map<String, dynamic>? params;
      final svc = svcCon((nombre, p) async {
        params = p;
        return {
          'ok': true,
          'accion': 'plus_cortesia',
          'aplicados': 2,
          'omitidos': 0,
          'fallidos': 0,
          'items': const [],
        };
      });
      await svc.accionLote(
        ids: ['a', 'b', 'a', 'a', 'b'],
        accion: 'plus_cortesia',
        dias: 15,
        motivo: 'x',
        opId: 'op-1',
      );
      expect(params!['p_ids'], ['a', 'b']);
    });
  });

  group('F1E-03 purga: éxito solo con ok explícito', () {
    test('Map sin ok → fallo con motivo', () async {
      final svc = svcCon((n, p) async => {'purgados': 3});
      final r = await svc.purgarVencidos();
      expect(r.ok, isFalse);
      expect(svc.motivoUltimoPurgar, isNotNull);
    });
    test('Map con ok true → éxito', () async {
      final svc = svcCon((n, p) async => {'ok': true, 'purgados': 3});
      final r = await svc.purgarVencidos();
      expect(r.ok, isTrue);
      expect(r.purgados, 3);
      expect(svc.motivoUltimoPurgar, isNull);
    });
    test('Map con ok false → fallo', () async {
      final svc =
          svcCon((n, p) async => {'ok': false, 'motivo': 'sin permiso'});
      final r = await svc.purgarVencidos();
      expect(r.ok, isFalse);
      expect(svc.motivoUltimoPurgar, 'sin permiso');
    });
  });

  group('F1E-04 parsers sin fantasmas ni ceros falsos', () {
    test('listar con respuesta malformada lanza, no devuelve []',
        () async {
      final svc = svcCon((n, p) async => {'otra': 'cosa'});
      expect(() => svc.listar(), throwsA(isA<InvitadoError>()));
    });
    test('listar con lista vacía real devuelve []', () async {
      final svc = svcCon((n, p) async => {'invitados': []});
      expect(await svc.listar(), isEmpty);
      expect(svc.omitidasUltimaLista, 0);
    });
    test('fila sin id cuenta como omitida, no como fantasma',
        () async {
      final svc = svcCon((n, p) async => {
            'invitados': [
              <String, dynamic>{},
              {'id': 'ok-1', 'nombre': 'Ana', 'estado': 'activo'},
            ],
          });
      final lista = await svc.listar();
      expect(lista.length, 1);
      expect(lista.single.id, 'ok-1');
      expect(svc.omitidasUltimaLista, 1);
    });
    test('resumen con Map vacío es error, no ceros', () async {
      final svc = svcCon((n, p) async => <String, dynamic>{});
      expect(await svc.resumen(), isNull);
      expect(svc.errorUltimoResumen, isNotNull);
    });
    test('infoPublica sin la clave lanza', () async {
      final svc = svcCon((n, p) async => {'otra': 1});
      expect(() => svc.infoPublica(), throwsA(isA<InvitadoError>()));
    });
    test('infoPublica con mapa vacío real devuelve {}', () async {
      final svc = svcCon((n, p) async => {'info_publica': {}});
      expect(await svc.infoPublica(), isEmpty);
    });
  });

  group('F1E-05 caché: una sola conversión de fechas', () {
    test('ida y vuelta toJson/fromJson conserva el instante', () {
      final r = InvitadoResumen.fromJson({
        'id': 'x',
        'nombre': 'Ana',
        'telefono': '58112233',
        'estado': 'activo',
        'creado_en': '2026-11-02T04:30:00Z',
        'caduca_en': '2026-12-01T05:00:00Z',
        'plus_hasta': '2026-11-20T05:00:00Z',
      });
      final j = r.toJson();
      // Serializado como instante UTC inequívoco.
      expect(j['creado_en'], '2026-11-02T04:30:00.000Z');
      final r2 = InvitadoResumen.fromJson(j);
      expect(r2.creadoEn, r.creadoEn);
      expect(r2.caducaEn, r.caducaEn);
      expect(r2.plusHasta, r.plusHasta);
    });
  });

  group('F1E-08 validación de info pública', () {
    test('URL del grupo sin código de invitación se rechaza', () {
      expect(
        validarValorInfoPublica(
            'whatsapp_grupo_url', 'https://chat.whatsapp.com/'),
        isNotNull,
      );
      expect(
        validarValorInfoPublica('whatsapp_grupo_url',
            'https://chat.whatsapp.com/AbC123xYz'),
        isNull,
      );
    });
    test('la ayuda de precio_mensualidad cita la tarifa vigente',
        () {
      final campo = clavesInfoPublica
          .firstWhere((c) => c.clave == 'precio_mensualidad');
      expect(campo.ayuda, contains('4000 CUP'));
    });
  });
}
