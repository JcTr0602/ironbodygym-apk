/// CORR-GINT A-8 (G-INT-09, adjudicación del pase Neon de
/// integración de Gestión): el memo de línea del motor.
///
/// - esExcepcionDeTransporte: solo socket, timeout,
///   cliente HTTP y handshake son evidencia de corte; un
///   error de programación o de formato NO marca «sin
///   conexión» (la versión anterior anotaba
///   `e is SessionExpired` ante cualquier excepción).
/// - Contrato de fuente: _reqAuth clasifica con el
///   ayudante, el memo lleva TTL y la vuelta a primer
///   plano lo invalida.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ironbody_gym/sync.dart';

void main() {
  group('esExcepcionDeTransporte', () {
    test('las cuatro de transporte SÍ son evidencia', () {
      expect(
          esExcepcionDeTransporte(
              const SocketException('sin ruta')),
          isTrue);
      expect(
          esExcepcionDeTransporte(
              TimeoutException('tardó', const Duration(seconds: 1))),
          isTrue);
      expect(
          esExcepcionDeTransporte(http.ClientException('cerró')),
          isTrue);
      expect(
          esExcepcionDeTransporte(
              const HandshakeException('tls roto')),
          isTrue);
    });

    test('lo demás NO dice nada de la red', () {
      expect(esExcepcionDeTransporte(const FormatException('json')),
          isFalse);
      expect(esExcepcionDeTransporte(StateError('mal estado')),
          isFalse);
      expect(esExcepcionDeTransporte(ArgumentError('mal arg')),
          isFalse);
      // SessionExpired tampoco es transporte: nace de un
      // 401 RECIBIDO — es línea, y _reqAuth lo trata en su
      // propia rama antes de consultar este ayudante.
      expect(esExcepcionDeTransporte(SessionExpired('401')), isFalse);
    });
  });

  test('contrato de fuente: clasificación, TTL e '
      'invalidación en la vuelta', () {
    final sync = File('lib/sync.dart').readAsStringSync();
    final i = sync.indexOf('Future<http.Response> _reqAuth(');
    expect(i, isNonNegative);
    final cuerpo = sync.substring(i, i + 1600);
    expect(cuerpo.contains('esExcepcionDeTransporte(e)'), isTrue);
    expect(cuerpo.contains('_anotarEnLinea(false)'), isTrue);
    expect(sync.contains('_ttlMemoEnLinea'), isTrue,
        reason: 'el memo de línea tiene TTL (30–60 s)');
    expect(sync.contains('void invalidarMemoEnLinea()'), isTrue);
    final main = File('lib/main.dart').readAsStringSync();
    final j = main.indexOf('Future<void> _alVolverPrimerPlano()');
    expect(j, isNonNegative);
    expect(
        main
            .substring(j, j + 700)
            .contains('invalidarMemoEnLinea()'),
        isTrue,
        reason: 'la vuelta a primer plano invalida el memo');
  });
}
