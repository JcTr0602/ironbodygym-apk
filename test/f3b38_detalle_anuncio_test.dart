// 1.48 (F3B-38): tocar un anuncio abre su detalle en
// la HojaAccion única — procedencia, título,
// fecha/alcance, cuerpo markdown desplazable y filas
// etiqueta/valor solo si el contenido las trae; sin
// acción de pie inventada.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/anuncios_admin.dart';
import 'package:ironbody_gym/ui/detalle_anuncio.dart';
import 'package:ironbody_gym/ui/hoja_accion.dart';

AnuncioAdmin _anuncio({
  String? categoria,
  String? ctaTexto,
  int? vistoClientes,
}) {
  return AnuncioAdmin(
    id: 7,
    titulo: 'Horario especial',
    cuerpoMd: 'El sábado abrimos **hasta las 12**.',
    audiencia: 'todos',
    clienteIds: const [],
    descartable: true,
    desde: null,
    hasta: null,
    activo: true,
    creadoEn: '2026-12-01T10:00:00Z',
    actualizadoEn: '2026-12-01T10:00:00Z',
    categoria: categoria,
    ctaTexto: ctaTexto,
    vistoClientes: vistoClientes,
  );
}

void main() {
  group('F3B-38 · detalleDeAnuncioAdmin (filas solo si las trae)', () {
    test('sin categoría, sin botón y sin conteos: solo Descartable', () {
      final d = detalleDeAnuncioAdmin(_anuncio(),
          ventanaTexto: 'Sin ventana: visible hasta retirarlo');
      expect(d.procedencia, 'Panel de anuncios');
      expect(d.titulo, 'Horario especial');
      expect(d.fechaAlcance,
          'Todos (clientes e invitados) · Sin ventana: visible hasta retirarlo');
      expect(d.filas.map((f) => f.etiqueta), ['Descartable']);
    });

    test('con categoría, botón y conteos: las filas aparecen', () {
      final d = detalleDeAnuncioAdmin(
          _anuncio(categoria: 'oferta', ctaTexto: 'Ver', vistoClientes: 12),
          ventanaTexto: 'Sin ventana: visible hasta retirarlo');
      expect(d.filas.map((f) => f.etiqueta),
          ['Categoría', 'Descartable', 'Botón', 'Visto por']);
      expect(
          d.filas.firstWhere((f) => f.etiqueta == 'Categoría').valor,
          'Oferta');
    });
  });

  testWidgets('la hoja enseña procedencia, fecha/alcance, '
      'filas y el markdown, sin pie de acciones', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final d = detalleDeAnuncioAdmin(
        _anuncio(categoria: 'urgente', ctaTexto: 'Reservar'),
        ventanaTexto: 'Sin ventana: visible hasta retirarlo');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            onPressed: () => mostrarDetalleAnuncioHoja(ctx, d),
            child: const Text('Abrir'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();

    expect(find.byType(HojaAccion), findsOneWidget);
    expect(find.text('Horario especial'), findsOneWidget);
    expect(find.text('Panel de anuncios'), findsOneWidget);
    expect(
        find.text('Todos (clientes e invitados) · '
            'Sin ventana: visible hasta retirarlo'),
        findsOneWidget);
    expect(find.text('Categoría'), findsOneWidget);
    expect(find.text('Urgente'), findsOneWidget);
    expect(find.text('Botón'), findsOneWidget);
    // El cuerpo markdown se renderiza (su texto vive).
    expect(find.textContaining('El sábado abrimos'), findsOneWidget);
    // Sin acción de pie inventada: ningún botón de
    // acción dentro de la hoja (solo la X de cerrar).
    expect(
        find.descendant(
            of: find.byType(HojaAccion),
            matching: find.byType(FilledButton)),
        findsNothing);
    expect(
        find.descendant(
            of: find.byType(HojaAccion),
            matching: find.byType(ElevatedButton)),
        findsNothing);
    expect(tester.takeException(), isNull);
  });
}
