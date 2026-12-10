/// P-GES-62 (1.48, F-COM): modelo único del aviso de la
/// bandeja WhatsApp — estados excluyentes con precedencia
/// cerrada, subgrupo «Sin dato de atraso», sección «Otros»
/// y búsqueda sin acentos.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/avisos_wa_modelo.dart';

Map<String, dynamic> aviso(String tipo, int cid,
        {Object? dias, String tel = '5351234567'}) =>
    {
      'tipo': tipo,
      'cliente_id': cid,
      'nombre': 'Cliente $cid',
      'telefono': tel,
      if (dias != null) 'dias_atraso': dias,
    };

void main() {
  group('clasificarAvisosWa: precedencia cerrada', () {
    List<AvisoClasificado> clasificar(
            List<Map<String, dynamic>> avisos,
            {Set<String> tocados = const {},
            Set<String> enviados = const {},
            Set<String> fallos = const {}}) =>
        clasificarAvisosWa(
          avisos,
          tocados: tocados,
          enviadosSistema: enviados,
          fallosSistema: fallos,
          tieneTelefono: (a) => '${a['telefono'] ?? ''}'.isNotEmpty,
        );

    test('atendido manda sobre enviado del sistema y fallo', () {
      final r = clasificar(
        [aviso('vencido', 7)],
        tocados: {'vencido_7'},
        enviados: {'vencimiento:7'},
        fallos: {'vencimiento:7'},
      );
      expect(r.single.estado, EstadoAvisoWa.atendido);
      expect(r.single.hecho, isTrue);
    });

    test('enviado del sistema manda sobre fallo y sin teléfono', () {
      final r = clasificar(
        [aviso('recibo', 8, tel: '')],
        enviados: {'recibo:8'},
        fallos: {'recibo:8'},
      );
      expect(r.single.estado, EstadoAvisoWa.enviadoSistema);
      expect(r.single.hecho, isTrue);
    });

    test('fallo activo es por clave tipo+cliente, no global', () {
      final r = clasificar(
        [aviso('vencido', 9), aviso('vencido', 10), aviso('cumple', 9)],
        fallos: {'vencimiento:9'},
      );
      expect(r[0].estado, EstadoAvisoWa.falloActivo);
      expect(r[1].estado, EstadoAvisoWa.pendiente);
      expect(r[2].estado, EstadoAvisoWa.pendiente);
    });

    test('sin teléfono y pendiente cierran la precedencia', () {
      final r = clasificar([
        aviso('por_vencer', 11, tel: ''),
        aviso('por_vencer', 12),
      ]);
      expect(r[0].estado, EstadoAvisoWa.sinTelefono);
      expect(r[1].estado, EstadoAvisoWa.pendiente);
      expect(r[1].hecho, isFalse);
    });

    test('un tipo sin espejo en el registro no hereda fallos', () {
      final r = clasificar(
        [aviso('otro_tipo', 13)],
        fallos: {'vencimiento:13'},
        enviados: {'vencimiento:13'},
      );
      expect(r.single.estado, EstadoAvisoWa.pendiente);
    });
  });

  group('grupoAtrasoVencidoWa', () {
    test('sin dias_atraso va a su subgrupo, no a 1–7 días', () {
      expect(grupoAtrasoVencidoWa(aviso('vencido', 1)), 'sin_dato');
    });
    test('fronteras 7 / 30 / 31', () {
      expect(grupoAtrasoVencidoWa(aviso('vencido', 1, dias: 7)),
          'recientes');
      expect(grupoAtrasoVencidoWa(aviso('vencido', 1, dias: 8)),
          'viejos');
      expect(grupoAtrasoVencidoWa(aviso('vencido', 1, dias: 30)),
          'viejos');
      expect(grupoAtrasoVencidoWa(aviso('vencido', 1, dias: 31)),
          'graves');
    });
  });

  group('búsqueda sin acentos', () {
    test('«jose» encuentra a «José» y «maria» a «María»', () {
      expect(nombreCoincideBusquedaWa('José Pérez', 'jose'), isTrue);
      expect(nombreCoincideBusquedaWa('María Núñez', 'nunez'), isTrue);
      expect(nombreCoincideBusquedaWa('José Pérez', 'ana'), isFalse);
      expect(nombreCoincideBusquedaWa('José Pérez', ''), isTrue);
    });
  });

  group('secciones conocidas', () {
    test('los cinco tipos de siempre tienen sección propia', () {
      for (final t in [
        'vencido',
        'vence_hoy',
        'por_vencer',
        'recibo',
        'cumple',
      ]) {
        expect(tiposSeccionBandejaWa.contains(t), isTrue, reason: t);
      }
      expect(tiposSeccionBandejaWa.contains('bienvenida'), isFalse);
    });
  });
}
