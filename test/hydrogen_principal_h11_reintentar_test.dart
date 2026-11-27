/// 1.39 (Hydrogen H-11, adjudicado CONFIRMADO): tres
/// avisos de fallo parcial informaban sin ofrecer
/// reintento en su propia superficie — el banner de
/// atención sin verificar, la fila «Pagaron el mes» sin
/// leer y la línea de turno sin leer — mientras el
/// banner de base sí lo ofrecía. (Existe refresco
/// global de la pantalla, pero ninguno de los tres
/// avisos lo ofrecía en su superficie.)
///
/// La corrección: cada aviso gana su «Reintentar» con el
/// patrón de _bannerFalloBase; el banner del Buzón
/// (nacido con la corrección de H-10) lo recibe también,
/// por ser el gemelo del de atención. En la fila del
/// mes, el botón solo existe en el estado sin leer.
///
/// Verificación: contratos de fuente sobre home.dart.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final home = File('lib/ui/home.dart').readAsStringSync();

  group('H-11: cada aviso de fallo parcial reintenta', () {
    test('el banner de atención reintenta su segundo pase',
        () {
      final ini = home.indexOf('Widget _bannerAtencionSinVerificar');
      final fin = home.indexOf('Future<void> _cargarBuzonDueno', ini);
      final cuerpo = home.substring(ini, fin);
      expect(cuerpo, contains('onPressed: () => _cargarAtencionDueno()'));
      expect(cuerpo, contains("Text('Reintentar')"));
    });

    test('el banner del Buzón reintenta su segundo pase',
        () {
      final ini = home.indexOf('Widget _bannerBuzonSinVerificar');
      // INT-E3 (cita E3-G, dirección G-A): _tarjetaBuzon
      // se jubiló — la rejilla del Buzón vive en el
      // bloque ACCIÓN; el método que sigue al banner es
      // _rejillaBuzon.
      final fin = home.indexOf('Widget _rejillaBuzon', ini);
      final cuerpo = home.substring(ini, fin);
      expect(cuerpo, contains('onPressed: () => _cargarBuzonDueno()'));
      expect(cuerpo, contains("Text('Reintentar')"));
    });

    test('la fila del mes solo ofrece reintento sin leer',
        () {
      expect(
          home,
          contains('alReintentar: _pagaronMesSinLeer\n'
              '                    ? () => _cargar(forceRefresh: true)\n'
              '                    : null,'));
      // _filaMiniMes solo pinta el botón si hay reintento.
      // (INT-E3, cita E3-G: _filaPulso se jubiló; la fila
      // del mes de la banda DINERO es _filaMiniMes.)
      final ini = home.indexOf('Widget _filaMiniMes');
      final fin = home.indexOf('Widget _avisoTurnosSinReporte', ini);
      final cuerpo = home.substring(ini, fin);
      expect(cuerpo, contains('if (alReintentar != null)'));
    });

    test('la línea de turno sin leer ofrece reintento',
        () {
      final ini = home.indexOf("if (_turnoSinLeer && _turnoActual == null)");
      final cuerpo = home.substring(ini, ini + 1400);
      expect(cuerpo, contains("'No se pudo leer el turno de hoy.'"));
      expect(cuerpo, contains("Text('Reintentar')"));
      expect(cuerpo, contains('_cargar(forceRefresh: true)'));
    });
  });
}
