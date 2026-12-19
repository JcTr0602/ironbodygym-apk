/// ACT-IMPL-3, 10, 16 y consumo de ACT-IMPL-2 (frente
/// Actividad) — funciones puras de la fusión:
///
/// - 3: la copia en cola de una op ya publicada en el feed
///   se descarta (por op_uuid exacto; una 'enviada' sin uuid
///   en el feed, por su llave aproximada). La llave corta el
///   día del HECHO (captura) y sin cliente exige el monto.
/// - 10: el orden de la fusión es por instante comparable
///   (pared habanera), no por texto.
/// - 2: esFiadoActividad — el campo manda en los dos
///   sentidos (el saldo con es_fiado=0 SÍ es cobro aunque
///   su texto empiece «fiado saldado»); montosFeedActividad
///   prefiere el dinero estructurado al parseo.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/actividad.dart';

void main() {
  group('ACT-IMPL-3 · opEnColaDescartadaPorFeed', () {
    const uuids = {'uuid-1', 'uuid-2'};
    // AUD-ACT-152 A-01: la vía aproximada ya no mira un
    // CONJUNTO de llaves: CONSUME uno a uno del contador de
    // restantes (cada test arma el suyo: el consumo muta).
    Map<String, int> restantes() =>
        {'suplementos||2026-11-23|300.00|0.00': 1};

    test('uuid publicado en el feed: se descarta en '
        'cualquier estado', () {
      for (final estado in [
        'pendiente',
        'error',
        'necesita_revision',
        'enviada',
        'rechazada'
      ]) {
        expect(
            opEnColaDescartadaPorFeed(
                estado: estado,
                opUuid: 'uuid-1',
                clave: 'otra|1|2026-11-23',
                uuidsEnFeed: uuids,
                restantesClaves: restantes()),
            isTrue,
            reason: estado);
      }
    });

    test('uuid NO publicado: no se descarta', () {
      expect(
          opEnColaDescartadaPorFeed(
              estado: 'pendiente',
              opUuid: 'uuid-9',
              clave: 'mensualidades|5|2026-11-23',
              uuidsEnFeed: uuids,
              restantesClaves: restantes()),
          isFalse);
    });

    test('enviada sin uuid en el feed pero con la llave: '
        'se descarta (contención de puente viejo)', () {
      expect(
          opEnColaDescartadaPorFeed(
              estado: 'enviada',
              opUuid: 'uuid-9',
              clave: 'suplementos||2026-11-23|300.00|0.00',
              uuidsEnFeed: uuids,
              restantesClaves: restantes()),
          isTrue);
    });

    test('A-01: la aproximada consume UNO A UNO — dos '
        'copias idénticas y una sola fila en el feed: solo '
        'se descarta una', () {
      final r = restantes();
      expect(
          opEnColaDescartadaPorFeed(
              estado: 'enviada',
              opUuid: 'uuid-9',
              clave: 'suplementos||2026-11-23|300.00|0.00',
              uuidsEnFeed: uuids,
              restantesClaves: r),
          isTrue);
      // La segunda copia (el segundo cobro, aún no
      // publicado) NO se descarta: la fila ya se consumió.
      // Con el conjunto de antes, desaparecía hasta el pull.
      expect(
          opEnColaDescartadaPorFeed(
              estado: 'enviada',
              opUuid: 'uuid-10',
              clave: 'suplementos||2026-11-23|300.00|0.00',
              uuidsEnFeed: uuids,
              restantesClaves: r),
          isFalse);
    });

    test('pendiente con la llave en el feed: NO se descarta '
        '(la aproximada solo contiene a las enviadas)', () {
      expect(
          opEnColaDescartadaPorFeed(
              estado: 'pendiente',
              opUuid: 'uuid-9',
              clave: 'suplementos||2026-11-23|300.00|0.00',
              uuidsEnFeed: uuids,
              restantesClaves: restantes()),
          isFalse);
    });

    test('sin uuid (op legada): la vía exacta no dispara', () {
      expect(
          opEnColaDescartadaPorFeed(
              estado: 'pendiente',
              opUuid: '',
              clave: 'x',
              uuidsEnFeed: uuids,
              restantesClaves: restantes()),
          isFalse);
    });
  });

  group('ACT-IMPL-3 · claveEmparejarActividad y día del hecho',
      () {
    test('con cliente: categoría|id|día de CAPTURA', () {
      final itemFeed = {
        'ts': '2026-11-24 09:00:00', // subió el martes
        'captura_ts': '2026-11-23 19:40:00', // se hizo el lunes
        'cliente_id': 5,
      };
      expect(diaHechoActividad(itemFeed), '2026-11-23');
      expect(
          claveEmparejarActividad(
              categoria: 'mensualidades',
              clienteId: 5,
              diaHecho: diaHechoActividad(itemFeed),
              montoCup: 2000,
              montoUsd: 0),
          'mensualidades|5|2026-11-23');
    });

    test('sin captura: el día es el del ts', () {
      expect(
          diaHechoActividad({'ts': '2026-11-24 09:00:00'}),
          '2026-11-24');
    });

    test('sin cliente: la llave lleva los montos (H3.1)', () {
      expect(
          claveEmparejarActividad(
              categoria: 'suplementos',
              clienteId: null,
              diaHecho: '2026-11-23',
              montoCup: 300,
              montoUsd: 0),
          'suplementos||2026-11-23|300.00|0.00');
      // Dos ventas externas del mismo día con montos
      // distintos ya no comparten llave.
      expect(
          claveEmparejarActividad(
              categoria: 'suplementos',
              clienteId: null,
              diaHecho: '2026-11-23',
              montoCup: 450,
              montoUsd: 0),
          isNot('suplementos||2026-11-23|300.00|0.00'));
    });
  });

  group('ACT-IMPL-10 · instanteComparableActividad', () {
    test('la mezcla real de formatos ordena por reloj, '
        'no por texto', () {
      // Servidor: «2026-11-23 21:00:00» (espacio, sin zona).
      // Cola: «2026-11-23T08:00:00-05:00» (ISO con offset).
      // Como TEXTO, la de las 08:00 quedaría ENCIMA
      // ('T' > ' '); por instante manda la de las 21:00.
      final noche = instanteComparableActividad('2026-11-23 21:00:00');
      final manana =
          instanteComparableActividad('2026-11-23T08:00:00-05:00');
      expect(noche.isAfter(manana), isTrue);
      final lista = ['2026-11-23T08:00:00-05:00', '2026-11-23 21:00:00'];
      lista.sort((a, b) => instanteComparableActividad(b)
          .compareTo(instanteComparableActividad(a)));
      expect(lista.first, '2026-11-23 21:00:00');
    });

    test('un instante UTC se convierte a pared habanera', () {
      // 2026-11-24T02:00Z = 2026-11-23 21:00 en La Habana:
      // el mismo instante comparable que el ts del servidor.
      expect(instanteComparableActividad('2026-11-24T02:00:00Z'),
          instanteComparableActividad('2026-11-23 21:00:00'));
    });

    test('ts ilegible cae a la época (al final)', () {
      expect(instanteComparableActividad(''),
          DateTime.utc(1970));
      expect(instanteComparableActividad('basura'),
          DateTime.utc(1970));
    });
  });

  group('ACT-IMPL-2 · esFiadoActividad', () {
    test('el campo manda: fiado=1 aunque el texto no lo diga',
        () {
      // El detalle de la venta fiada del servidor NO contiene
      // la palabra «fiado»: sin campo, el respaldo no dispara.
      expect(
          esFiadoActividad({
            'es_fiado': 1,
            'detalle': 'Whey x3 (100 c/u) = 300 CUP · stock 19'
          }),
          isTrue);
    });

    test('el campo manda al revés: el SALDO (es_fiado=0) no '
        'es fiado aunque su texto empiece «fiado saldado»',
        () {
      expect(
          esFiadoActividad({
            'es_fiado': 0,
            'detalle': 'fiado saldado: Whey x3 — 100 CUP'
          }),
          isFalse);
    });

    test('sin campo: el respaldo por texto de siempre', () {
      expect(
          esFiadoActividad({'detalle': 'Venta al fiado de Whey'}),
          isTrue);
      expect(
          esFiadoActividad({'detalle': 'fiado pagado ayer'}),
          isFalse);
      expect(
          esFiadoActividad({'detalle': 'un cliente confiado'}),
          isFalse);
      expect(esFiadoActividad({'detalle': 'Whey x1 — 100 CUP'}),
          isFalse);
    });
  });

  group('ACT-IMPL-2 · montosFeedActividad', () {
    test('con campos: el dinero estructurado manda y el '
        'respaldo ni se mira', () {
      final m = montosFeedActividad(
          {'monto_cup': 300, 'monto_usd': 0, 'detalle': 'x 999 CUP'},
          (999, 0));
      expect(m.$1, 300);
      expect(m.$2, 0);
    });

    test('venta x3 en USD: el total estructurado, no el '
        'unitario del texto', () {
      final m = montosFeedActividad(
          {'monto_usd': 75, 'detalle': 'Pre x3 — 25 USD'}, (0, 25));
      expect(m.$1, 0);
      expect(m.$2, 75);
    });

    test('sin campos: cae al respaldo (parseo del detalle)',
        () {
      final m = montosFeedActividad({'detalle': 'Whey — 100 CUP'},
          (100, 0));
      expect(m.$1, 100);
    });

    test('solo un campo presente: el otro vale 0, no el '
        'respaldo', () {
      final m = montosFeedActividad({'monto_cup': 200}, (0, 50));
      expect(m.$1, 200);
      expect(m.$2, 0);
    });
  });
}
