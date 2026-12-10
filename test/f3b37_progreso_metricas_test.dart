// 1.48 (F3B-37): la métrica en dos capas — la cabecera
// del gráfico siempre con último valor y fecha desde 1
// punto, y el desplegable «Datos (n)» con fecha y valor
// por punto.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/grafico_metrica.dart';

PuntoSerie _p(int dia, double v) =>
    PuntoSerie(DateTime.utc(2026, 11, dia, 15), v);

void main() {
  group('F3B-37 · ultimoPuntoSerie / serieCronologica (PURO)', () {
    test('el último es el cronológico, no el primero de la lista', () {
      final s = [_p(10, 100), _p(3, 98), _p(20, 101)];
      expect(ultimoPuntoSerie(s)!.valor, 101);
      expect(serieCronologica(s).map((e) => e.valor), [98, 100, 101]);
      // La lista recibida no se toca.
      expect(s.map((e) => e.valor), [100, 98, 101]);
    });

    test('serie vacía: último null', () {
      expect(ultimoPuntoSerie(const []), isNull);
    });
  });

  testWidgets('con 1 punto: cabecera con último valor y fecha '
      'y «Datos (1)»', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: GraficoMetricaGestion(
            titulo: 'Evolución de peso',
            unidad: 'kg',
            puntos: [_p(5, 99.5)],
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('Último: 99.5 kg'), findsOneWidget);
    expect(find.text('Datos (1)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('con 3 puntos: cabecera con el último y '
      '«Datos (3)» desplegable con fecha y valor por punto',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: GraficoMetricaGestion(
            titulo: 'Evolución de peso',
            unidad: 'kg',
            puntos: [_p(20, 101), _p(3, 98), _p(10, 100)],
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('Último: 101.0 kg'), findsOneWidget);
    expect(find.text('Datos (3)'), findsOneWidget);
    await tester.tap(find.text('Datos (3)'));
    await tester.pumpAndSettle();
    // Cada punto con su valor en su fila de datos.
    expect(find.text('101.0 kg'), findsWidgets);
    expect(find.text('100.0 kg'), findsWidgets);
    expect(find.text('98.0 kg'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
