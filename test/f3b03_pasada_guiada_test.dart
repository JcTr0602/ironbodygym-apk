// F3B-03 (1.48): la pasada guiada de avisos — un cliente
// por pantalla, progreso, teléfono visible, zona inferior
// con «Abrir WhatsApp» + «Ya avisé», «Cobrar» discreto y
// resumen final de lo registrado.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/bandeja_whatsapp.dart';

Map<String, dynamic> _aviso(String tipo, String nombre, String tel) => {
      'tipo': tipo,
      'cliente_id': 7,
      'nombre': nombre,
      'telefono': tel,
      'detalle': 'Su mensualidad vence hoy',
      'mensaje': 'Hola',
    };

void main() {
  test('ordenarAvisosPasada: vencido antes que cumple, sin mutar', () {
    final entrada = [
      _aviso('cumple', 'Ana', '51111111'),
      _aviso('vencido', 'Beto', '52222222'),
      _aviso('recibo', 'Cora', '53333333'),
    ];
    final orden = ordenarAvisosPasada(entrada);
    expect(orden.map((a) => a['tipo']).toList(),
        ['vencido', 'recibo', 'cumple']);
    expect(entrada.first['tipo'], 'cumple');
  });

  testWidgets('pasada: un cliente por pantalla y resumen al final',
      (tester) async {
    final registrados = <String>[];
    final abiertos = <String>[];
    var cobros = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: PasadaGuiadaScreen(
          avisos: [
            _aviso('vencido', 'Beto Pérez', '52222222'),
            _aviso('cumple', 'Ana Díaz', '51111111'),
          ],
          alAbrirWhatsApp: (a) async =>
              abiertos.add('${a['nombre']}'),
          // A10-28·i: alYaAvise ahora devuelve si persistió.
          alYaAvise: (a) async {
            registrados.add('${a['nombre']}');
            return true;
          },
          alCobrar: (_) => cobros++,
        ),
      ),
    );
    await tester.pump();

    // Progreso y primer cliente, con su teléfono visible.
    expect(find.text('Cliente 1 de 2'), findsOneWidget);
    expect(find.text('Beto Pérez'), findsWidgets);
    expect(find.text('52222222'), findsWidgets);
    expect(find.text('Abrir WhatsApp'), findsOneWidget);
    expect(find.text('Ya avisé'), findsOneWidget);
    // «Renovar» no aparece como atajo en esta superficie.
    expect(find.textContaining('Renovar'), findsNothing);

    await tester.tap(find.text('Abrir WhatsApp'));
    await tester.pump();
    expect(abiertos, ['Beto Pérez']);
    // Abrir WhatsApp NO registra: sigue el mismo cliente.
    expect(find.text('Cliente 1 de 2'), findsOneWidget);
    expect(registrados, isEmpty);

    await tester.tap(find.text('Cobrar'));
    await tester.pump();
    expect(cobros, 1);

    await tester.tap(find.text('Ya avisé'));
    await tester.pump();
    expect(registrados, ['Beto Pérez']);
    expect(find.text('Cliente 2 de 2'), findsOneWidget);
    expect(find.text('Ana Díaz'), findsWidgets);

    // Saltar no registra: el resumen lo cuenta como no avisado.
    await tester.tap(find.text('Saltar este aviso'));
    await tester.pump();
    expect(find.text('Pasada terminada'), findsOneWidget);
    expect(find.text('Avisaste a 1 de 2'), findsOneWidget);
    expect(find.textContaining('Quedaron 1 sin avisar'), findsOneWidget);
  });
}
