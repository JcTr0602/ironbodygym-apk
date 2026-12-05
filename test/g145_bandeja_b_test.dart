// Gestión 1.45 · Bandeja de Avisos WhatsApp, variante B:
// el parseo del registro de envíos automáticos
// (`envios_automaticos_listar`) y sus reglas de cruce
// con la bandeja manual — problemas del día, claves que
// el sistema ya envió y rótulos en llano. La fuente
// nunca lanza: una respuesta rota es null y la bandeja
// sigue como siempre.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/avisos_automaticos.dart';

Map<String, dynamic> _respuesta() => {
      'ok': true,
      'fecha': '2026-12-05',
      'resumen': {
        'total': 6,
        'enviados': 3,
        'fallidos': 1,
        'sin_whatsapp': 1,
        'sin_telefono': 1,
        'saltados': 0,
        'sembrados': 0,
      },
      'envios': [
        {
          'tipo': 'vencimiento',
          'estado': 'fallido',
          'nombre': 'Reinier Duarte Labañino',
          'cliente_id': 21,
          'telefono': '53112233',
          'motivo': 'el número no tiene WhatsApp',
          'fecha_envio': '2026-12-05T12:02:00+00:00',
          'emisor': 'avisos_07h',
        },
        {
          'tipo': 'comprobante',
          'estado': 'enviado',
          'nombre': 'Yarisey Hernandez',
          'cliente_id': 33,
          'fecha_envio': '2026-12-05T02:00:00+00:00',
          'emisor': 'comprobantes_21h',
        },
        {
          'tipo': 'regalo_cumpleanos',
          'estado': 'enviado',
          'nombre': 'Freddy Soler Pacheco',
          'cliente_id': 59,
          'fecha_envio': '2026-12-05T13:56:00+00:00',
          'emisor': 'regalos',
        },
        {
          'tipo': 'vencimiento',
          'estado': 'sin_telefono',
          'nombre': 'Liaris Pasos Ruiz',
          'cliente_id': 83,
          'fecha_envio': '2026-12-05T12:02:00+00:00',
          'emisor': 'avisos_07h',
        },
        {
          'tipo': 'bienvenida',
          'estado': 'enviado',
          'nombre': 'Nuevo Uno',
          'invitado_id': 7,
          'fecha_envio': '2026-12-05T15:00:00+00:00',
          'emisor': 'bienvenida',
        },
      ],
    };

void main() {
  test('parsea resumen y envíos con sus tipos', () {
    final r = parsearRegistroEnviosHoy(_respuesta());
    expect(r, isNotNull);
    expect(r!.resumen['total'], 6);
    expect(r.envios.length, 5);
    expect(r.envios.first.nombre, 'Reinier Duarte Labañino');
    expect(r.envios.first.fechaEnvio, isNotNull);
  });

  test('problemas = fallidos + sin_whatsapp + sin_telefono '
      'del resumen; fallosHoy filtra los envíos', () {
    final r = parsearRegistroEnviosHoy(_respuesta())!;
    expect(r.problemas, 3);
    expect(r.fallosHoy.map((e) => e.nombre),
        ['Reinier Duarte Labañino', 'Liaris Pasos Ruiz']);
  });

  test('las claves del sistema cruzan el vocabulario: '
      'comprobante→recibo, regalo→cumple; la bienvenida '
      'no tiene espejo en la bandeja', () {
    final r = parsearRegistroEnviosHoy(_respuesta())!;
    expect(r.clavesEnviadasSistema,
        {'recibo:33', 'cumple:59'});
    expect(r.horaEnvioSistema('recibo', 33), isNotNull);
    expect(r.horaEnvioSistema('vencimiento', 21), isNull,
        reason: 'el vencimiento de Reinier FALLÓ: no es '
            'un envío del sistema');
  });

  test('rótulos en llano del fallo', () {
    final r = parsearRegistroEnviosHoy(_respuesta())!;
    final fallo = r.fallosHoy.first;
    expect(fallo.rotuloTipo, 'Vencimiento automático');
    expect(fallo.rotuloProblema, 'el número no tiene WhatsApp');
    final sinTel = r.fallosHoy.last;
    expect(sinTel.rotuloProblema, 'sin teléfono registrado');
  });

  test('respuestas rotas o sin permiso → null (la '
      'bandeja sigue sin la parte automática)', () {
    expect(parsearRegistroEnviosHoy(null), isNull);
    expect(parsearRegistroEnviosHoy('texto'), isNull);
    expect(
        parsearRegistroEnviosHoy(
            {'ok': false, 'error': 'Solo el personal del gym.'}),
        isNull);
    expect(parsearRegistroEnviosHoy({'ok': true}), isNotNull,
        reason: 'ok sin envíos = día sin automáticos, '
            'no un fallo');
  });

  test('la fuente con puerto inyectado nunca lanza', () async {
    final ok = await leerRegistroEnviosHoy(
        puerto: () async => _respuesta());
    expect(ok, isNotNull);
    final roto = await leerRegistroEnviosHoy(
        puerto: () async => throw Exception('sin red'));
    expect(roto, isNull);
  });
}
