/// 1.35 (UI-25) — la fuente de marca en los titulares.
/// 1.40 (ADJ-TIPO-01/02) — el cuerpo también es Barlow.
///
/// Lo que se fija:
/// - Los roles de cifra grande de `AppTexto` (display,
///   displayPequeno, metrica, pinDigitos) llevan la
///   familia embebida «Barlow Condensed»; tituloPagina
///   y TODOS los roles de cuerpo llevan «Barlow» (la
///   familia completa). La frontera 1.35 «el cuerpo en
///   la fuente del sistema» quedó derogada por Jc.
/// - Las familias están declaradas en pubspec.yaml con
///   sus pesos y los archivos viven en assets/fonts/.
/// - La fuente REAL del paquete se carga y se usa: el
///   mismo importe pintado con `display` mide distinto
///   que con la fuente de test por defecto (si la
///   familia no cargara, Flutter caería a la de reserva
///   y el ancho sería el de los bloques de test).
/// - Con la fuente real, dos importes de dígitos
///   distintos alineados a la derecha ocupan el MISMO
///   ancho (las tabulares de la feature `tnum`, la
///   forense del archivo está en el informe de la
///   pieza: 475/498 ud. exactas por dígito).
///
/// Antes de la pieza ningún rol declaraba familia y el
/// pubspec no tenía sección fonts: todo esto fallaba.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('las cifras grandes llevan Condensed y el '
      'cuerpo lleva Barlow (ADJ-TIPO-02)', () {
    expect(AppTexto.display.fontFamily, 'Barlow Condensed');
    expect(
        AppTexto.displayPequeno.fontFamily, 'Barlow Condensed');
    expect(AppTexto.metrica.fontFamily, 'Barlow Condensed');
    expect(AppTexto.pinDigitos.fontFamily, 'Barlow Condensed');
    expect(AppTexto.display.fontFamily, AppTexto.familiaDisplay);
    expect(AppTexto.familiaCuerpo, 'Barlow');
    // tituloPagina y los roles de cuerpo: familia Barlow.
    expect(AppTexto.tituloPagina.fontFamily, 'Barlow');
    for (final rol in [
      AppTexto.titulo,
      AppTexto.subtitulo,
      AppTexto.cuerpo,
      AppTexto.secundario,
      AppTexto.etiqueta,
      AppTexto.metadato,
      AppTexto.minuscula,
      AppTexto.cifraFila,
      AppTexto.cabeceraSeccion,
      AppTexto.cabeceraPanel,
    ]) {
      expect(rol.fontFamily, AppTexto.familiaCuerpo,
          reason: 'rol de cuerpo sin la familia de la casa: $rol');
      expect(rol.fontFamilyFallback,
          contains(AppTexto.familiaRespaldo),
          reason: 'rol de cuerpo sin red de rescate: $rol');
    }
    // Las cifras de los roles de dinero conservan la
    // feature tabular (con Barlow es real, no decorativa).
    expect(AppTexto.display.fontFeatures,
        contains(const FontFeature.tabularFigures()));
    expect(AppTexto.metrica.fontFeatures,
        contains(const FontFeature.tabularFigures()));
  });

  test('pubspec declara la familia con dos pesos y los '
      'archivos existen', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('family: Barlow Condensed'));
    expect(pubspec,
        contains('assets/fonts/BarlowCondensed-SemiBold.ttf'));
    expect(pubspec,
        contains('assets/fonts/BarlowCondensed-Bold.ttf'));
    for (final ruta in [
      'assets/fonts/BarlowCondensed-SemiBold.ttf',
      'assets/fonts/BarlowCondensed-Bold.ttf',
      'assets/fonts/OFL.txt',
    ]) {
      expect(File(ruta).existsSync(), isTrue, reason: ruta);
    }
    // El presupuesto de peso de la pieza: los dos TTF
    // juntos quedan en la franja 100-200 KB recortada.
    final total =
        File('assets/fonts/BarlowCondensed-SemiBold.ttf')
                .lengthSync() +
            File('assets/fonts/BarlowCondensed-Bold.ttf')
                .lengthSync();
    expect(total, lessThan(200 * 1024));
    expect(total, greaterThan(100 * 1024));
  });

  test('pubspec declara la familia Barlow con sus 6 '
      'archivos (ADJ-TIPO-01)', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('family: Barlow'));
    var totalBarlow = 0;
    for (final ruta in [
      'assets/fonts/Barlow-Regular.ttf',
      'assets/fonts/Barlow-Italic.ttf',
      'assets/fonts/Barlow-Medium.ttf',
      'assets/fonts/Barlow-SemiBold.ttf',
      'assets/fonts/Barlow-Bold.ttf',
      'assets/fonts/Barlow-ExtraBold.ttf',
    ]) {
      expect(pubspec, contains(ruta), reason: ruta);
      expect(File(ruta).existsSync(), isTrue, reason: ruta);
      totalBarlow += File(ruta).lengthSync();
    }
    // Presupuesto de la pieza: ~251 KB los 6 TTF.
    expect(totalBarlow, greaterThan(200 * 1024));
    expect(totalBarlow, lessThan(300 * 1024));
    // NO se empaqueta Condensed ExtraBold: ningún rol
    // de Gestión pide w800 en Condensed.
    expect(
        File('assets/fonts/BarlowCondensed-ExtraBold.ttf')
            .existsSync(),
        isFalse);
  });

  testWidgets('la fuente real del paquete pinta las '
      'cifras: anchos tabulares y huella propia', (t) async {
    // Cargar la familia DESDE el bundle de assets (lo
    // que el pubspec declara), como hace el motor al
    // arrancar la app.
    await t.runAsync(() async {
      final loader = FontLoader('Barlow Condensed');
      for (final ruta in [
        'assets/fonts/BarlowCondensed-SemiBold.ttf',
        'assets/fonts/BarlowCondensed-Bold.ttf',
      ]) {
        final datos = await File(ruta).readAsBytes();
        loader.addFont(Future.value(
            ByteData.view(datos.buffer)));
      }
      await loader.load();
    });

    Future<Size> medir(TextStyle estilo, String texto) async {
      await t.pumpWidget(MaterialApp(
        theme: AppTema.tacticoOscuro(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: Text(texto, style: estilo),
          ),
        ),
      ));
      await t.pump();
      return t.getSize(find.text(texto));
    }

    // Huella propia: con la familia real, el importe NO
    // mide lo que mediría con la fuente de reserva (el
    // estilo de contraste se construye a mano: copyWith
    // con fontFamily null NO limpia la familia).
    const sinFamilia = TextStyle(
      fontSize: 22,
      fontWeight: FontWeight.bold,
      letterSpacing: -0.25,
      height: 1.2,
      fontFeatures: [FontFeature.tabularFigures()],
    );
    final conMarca = await medir(AppTexto.metrica, '\$9 999');
    final sinMarca = await medir(sinFamilia, '\$9 999');
    expect((conMarca.width - sinMarca.width).abs(),
        greaterThan(1));

    // Tabulares en pantalla: dos importes con dígitos
    // distintos ocupan exactamente el mismo ancho.
    final a = await medir(AppTexto.metrica, '\$1 111');
    final b = await medir(AppTexto.metrica, '\$9 999');
    expect(a.width, b.width);
  });
}
