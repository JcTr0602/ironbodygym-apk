import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/carga_honesta.dart';
import 'package:ironbody_gym/clientes_cli.dart';
import 'package:ironbody_gym/tipos_pago.dart';

/// Familia F-CLI (Gestión 1.48): P-GES-34…47 contra la lógica
/// pura de `lib/clientes_cli.dart`.
void main() {
  final t0 = DateTime(2026, 12, 10, 9, 0);

  group('P-GES-34 guardia única y triestado por sección', () {
    test('reentrada rechazada y bandera liberada en finally', () async {
      final g = GuardiaAccionSensible();
      var llamadas = 0;
      Future<DesenlaceAccion> accion() async {
        llamadas++;
        return DesenlaceAccion.confirmado;
      }

      final r1 = g.ejecutar(accion);
      final r2 = await g.ejecutar(accion); // en curso: rechazada
      expect(r2, isNull);
      expect(await r1, DesenlaceAccion.confirmado);
      expect(llamadas, 1);
      expect(g.enCurso, isFalse);
    });
    test('excepción = fallo nombrado; sin confirmar tiene texto propio',
        () async {
      final g = GuardiaAccionSensible();
      expect(await g.ejecutar(() async => throw StateError('x')),
          DesenlaceAccion.sinConfirmar);
      expect(textoDesenlaceAccion(DesenlaceAccion.sinConfirmar),
          contains('sin confirmar'));
    });
    test('secciones tipadas, no por texto', () {
      expect(SeccionFicha.values, contains(SeccionFicha.tarifaEspecial));
      expect(SeccionFicha.values.length, 9);
    });
    // Adopción en la ficha (P-GES-34): la guardia construida
    // arriba quedó adoptada DENTRO de cada acción sensible;
    // las banderas por acción que sustituía están retiradas.
    group('adopción en lib/ui/ficha.dart (fuente)', () {
      final src = File('lib/ui/ficha.dart').readAsStringSync();
      test('la ficha instancia la guardia única una sola vez', () {
        expect('GuardiaAccionSensible('.allMatches(src).length, 1);
        expect(src, contains('GuardiaAccionSensible _guardiaAcciones'));
        expect(src, contains('_guardiaAcciones.ejecutar'));
        // El desenlace de fallo se nombra con el texto de la
        // guardia, no con un literal suelto de la ficha.
        expect(src, contains('textoDesenlaceAccion('));
      });
      test('cada acción sensible pasa por la guardia única', () {
        for (final entrada in [
          '_pagar() => _conGuardaFicha(_pagarFlujo)',
          '_renovar() => _conGuardaFicha(_renovarFlujo)',
          '_venderDesdeFicha()',
          '_regalarMes() => _conGuardaFicha(_regalarMesFlujo)',
          '_regalarMesCortesia()',
          '_conGuardaFicha(() => _corregirPagoFlujo(p))',
          '_congelar() => _conGuardaFicha(_congelarFlujo)',
        ]) {
          expect(src, contains(entrada), reason: entrada);
        }
      });
      test('banderas por acción retiradas (sin doble mecanismo)', () {
        for (final bandera in [
          'bool _actuandoFicha',
          'bool _cobroDialogoEnCurso',
          'bool _regaloEnCurso',
          'bool _cortesiaEnCurso',
        ]) {
          expect(src, isNot(contains(bandera)), reason: bandera);
        }
        // La foto NO es acción sensible de la pieza y su
        // bandera pinta el botón deshabilitado: se queda.
        expect(src, contains('bool _fotoDialogoEnCurso'));
      });
    });
  });

  group('P-GES-35 teléfono canónico único', () {
    test('normaliza +53 y espacios a 8 dígitos', () {
      expect(telefonoCanonico('+53 5819 1577'), '58191577');
      expect(telefonoCanonico('58191577'), '58191577');
    });
    test('inválido = null; borrar deja vacío limpio', () {
      expect(telefonoCanonico('123'), isNull);
      expect(telefonoAlBorrar('   '), '');
    });
    test('wa.me solo desde el canónico, con 53', () {
      expect(enlaceWaMe('58191577'), 'https://wa.me/5358191577');
      expect(enlaceWaMe('123'), isNull);
      expect(enlaceWaMe(null), isNull);
    });
    test('historial declara su alcance', () {
      expect(pieHistorialFicha(conFiltro: false), 'Muestra reciente');
      expect(pieHistorialFicha(conFiltro: true), contains('filtro'));
    });
  });

  group('P-GES-36 regresión de las reglas de oro de Inscribir', () {
    test('menor abre en su mensualidad (3000), sin oferta preseleccionada', () {
      const menores = TipoPago(
          id: 'menores',
          nombre: 'Mensualidad menores',
          monto: 3000,
          dias: 30,
          soloMenores: true);
      const oferta =
          TipoPago(id: 'oferta50', nombre: 'Oferta 50%', monto: 1500, dias: 30);
      final r = tipoInicialPago([oferta, menores], menor: true);
      expect(r!.id, 'menores');
      expect(r.monto, 3000);
    });
    test('carnet con formato imposible NO bloquea', () {
      final v = validarInscripcion(
          nombre: 'Ana', telefono: '58191577', carnet: '999');
      expect(v.esValida, isTrue);
      expect(v.erroresPorCampo.containsKey('carnet'), isFalse);
    });
    test('foto inexistente no rompe el guardado', () {
      final v = validarInscripcion(
          nombre: 'Ana', telefono: '', carnet: '', rutaFoto: '/no/existe.jpg');
      expect(v.esValida, isTrue);
    });
    test('errores bajo el campo: nombre vacío y teléfono malo', () {
      final v = validarInscripcion(nombre: ' ', telefono: '123', carnet: '');
      expect(v.primerCampoConError, 'nombre');
      expect(v.erroresPorCampo['telefono'], isNotNull);
    });
  });

  group('P-GES-37 Buscar honesto', () {
    test('sin verificar precede a cualquier vacío (nunca «0 clientes»)', () {
      expect(estadoFilaBuscar(verificado: false, cargando: true, visibles: 0),
          EstadoFilaVisible.sinVerificar);
      expect(estadoFilaBuscar(verificado: true, cargando: false, visibles: 0),
          EstadoFilaVisible.vacioVerificado);
    });
    test('edad 50+ incluye los 50', () {
      expect(edadEnBanda(50, '50+'), isTrue);
      expect(edadEnBanda(49, '50+'), isFalse);
    });
    test('«Sin carnet» deshabilita la edad con explicación', () {
      final r = edadHabilitada(filtroSinCarnet: true);
      expect(r.habilitada, isFalse);
      expect(r.explicacion, isNotNull);
    });
    test('cliente se resuelve por id; jamás cliente 0', () {
      final lista = [
        {'id': 7, 'nombre': 'Ana'}
      ];
      expect(clientePorId(lista, 7)?['nombre'], 'Ana');
      expect(clientePorId(lista, 0), isNull);
      expect(clientePorId(lista, 99), isNull);
    });
    test('interrumpir avisos no borra pendientes ni finge completados', () {
      const p = ProgresoAvisos(pendientes: [1, 2], enviados: [3]);
      expect(p.completado, isFalse);
      expect(p.texto, contains('Quedan 2'));
    });
  });

  group('P-GES-38 listas de cobro: clasificación única', () {
    final casa = {9};
    test('Casa fuera de cobrables; ventas a Casa son otra vía', () {
      expect(esCobrableCli({'id': 9}, idsCasa: casa), isFalse);
      expect(esCobrableCli({'id': 8}, idsCasa: casa), isTrue);
      expect(
          esCobrableCli({'id': 8, 'en_pausa': true}, idsCasa: casa), isFalse);
    });
    test('motivo de no avisable por exclusión', () {
      expect(
          motivoNoAvisableCli({'id': 9}, idsCasa: casa), MotivoNoAvisable.casa);
      expect(motivoNoAvisableCli({'id': 8}, idsCasa: casa),
          MotivoNoAvisable.sinTelefono);
      expect(
          motivoNoAvisableCli({'id': 8, 'telefono': '58191577'}, idsCasa: casa),
          MotivoNoAvisable.esCobrable);
      expect(esAvisableCli({'id': 8, 'telefono': '58191577'}, idsCasa: casa),
          isTrue);
    });
    test('bandas con tabla de fronteras única', () {
      expect(bandaAtraso(-1), BandaAtraso.alDia);
      expect(bandaAtraso(0), BandaAtraso.venceHoy);
      expect(bandaAtraso(7), BandaAtraso.semana);
      expect(bandaAtraso(8), BandaAtraso.mes);
      expect(bandaAtraso(31), BandaAtraso.masDeMes);
    });
  });

  group('P-GES-39 snapshot que no inventa', () {
    test('campo ausente ≠ hecho: sin «Inactivo» ni ceros inventados', () {
      final f = EstadoFuente<Map<String, dynamic>>.datos({}, verificadoEn: t0);
      expect(campoSnapshot<bool>(f, 'plus_activo'), isNull);
      expect(lineaPlusSnapshot(f), 'Plus · Sin verificar');
    });
    test('línea Plus siempre presente, también sin sesión', () {
      final sinVerificar = EstadoFuente<Map<String, dynamic>>.cargando();
      expect(lineaPlusSnapshot(sinVerificar), contains('Plus'));
      expect(puedeEnviarConPlus(sinVerificar), isFalse);
      final activo = EstadoFuente<Map<String, dynamic>>.datos(
          {'plus_activo': true},
          verificadoEn: t0);
      expect(lineaPlusSnapshot(activo), 'Plus · Activo');
      expect(puedeEnviarConPlus(activo), isTrue);
    });
  });

  group('P-GES-40 verificación de acceso y destinatario del PIN', () {
    test('desconocido ≠ Activo', () {
      final f = EstadoFuente<Map<String, dynamic>>.cargando();
      expect(estadoVerificacionDesde(f), EstadoVerificacionAcceso.verificando);
      expect(textoVerificacionAcceso(EstadoVerificacionAcceso.desconocido),
          'Sin verificar');
      final activo = EstadoFuente<Map<String, dynamic>>.datos({'activo': true},
          verificadoEn: t0);
      expect(estadoVerificacionDesde(activo), EstadoVerificacionAcceso.activo);
    });
    test('modal nombra destinatario con número normalizado', () {
      expect(destinatarioPin(nombre: 'Ana', telefonoCrudo: '+53 5819 1577'),
          'Ana · 58191577');
    });
  });

  group('P-GES-41 marcas', () {
    test('confirmación nombra ejercicio, peso y fecha; sello se queda', () {
      final txt = textoConfirmacionMarca(
          ejercicio: 'Press banca', pesoKg: 100.0, fecha: '2026-12-01');
      expect(txt, contains('Press banca'));
      expect(txt, contains('100,0 kg'));
      expect(txt, contains('Verificada por el staff'));
    });
    test('orden por trabajo pendiente', () {
      final r = ordenarMarcasPorPendiente([1, 2, 3], (m) => m == 2);
      expect(r, [1, 3, 2]);
    });
  });

  group('P-GES-42 medidas: serie única y parseo tolerante', () {
    test('NaN/no finitos se descartan con motivo, sin tumbar nada', () {
      final r = construirSerieMetrica([
        {'fecha': '2026-12-01', 'peso_kg': 80.0},
        {'fecha': '2026-12-02', 'peso_kg': double.nan},
        {'fecha': 'ilegible', 'peso_kg': 81.0},
        {'fecha': '2026-12-03', 'peso_kg': '82,5'},
      ], 'peso_kg');
      expect(r.puntos.length, 2);
      expect(r.puntos.last.valor, 82.5);
      expect(r.descartes.length, 2);
      expect(r.descartes.first.motivo, contains('no numérico'));
    });
    test('desempate estable en la misma fecha', () {
      final r = construirSerieMetrica([
        {'fecha': '2026-12-01', 'peso_kg': 80.0},
        {'fecha': '2026-12-01', 'peso_kg': 81.0},
      ], 'peso_kg');
      expect(r.puntos.map((p) => p.valor), [80.0, 81.0]);
    });
    test('parseo tolerante de texto con coma', () {
      expect(parseNumeroTolerante('1.234,5'.replaceAll('.', '')), 1234.5);
      expect(parseNumeroTolerante('abc'), isNull);
      expect(parseNumeroTolerante(double.infinity), isNull);
    });
  });

  group('P-GES-43 riesgo y por cobrar', () {
    test('pago válido: importe finito > 0 y fecha legible', () {
      expect(esPagoValidoRiesgo({'monto': 100, 'fecha': '2026-12-01'}), isTrue);
      expect(esPagoValidoRiesgo({'monto': 0, 'fecha': '2026-12-01'}), isFalse);
      expect(esPagoValidoRiesgo({'monto': 100, 'fecha': 'x'}), isFalse);
    });
    test('días calendario de La Habana, no 24 h flotantes', () {
      expect(
          diasCalendarioHabana(
              DateTime(2026, 12, 1, 23, 0), DateTime(2026, 12, 3, 1, 0)),
          2);
    });
    test('total de Por cobrar solo con TODAS las cubetas verificadas', () {
      final ok = EstadoFuente<double>.datos(100, verificadoEn: t0);
      final cargando = EstadoFuente<double>.cargando();
      expect(totalPorCobrarSiCompleto([CubetaPorCobrar('Vencidos', ok)]), 100);
      expect(
          totalPorCobrarSiCompleto([
            CubetaPorCobrar('Vencidos', ok),
            CubetaPorCobrar('Fiados', cargando)
          ]),
          isNull);
    });
    test('H-03: cubetas homónimas no se pisan en el juicio de completo',
        () {
      final ok = EstadoFuente<double>.datos(100, verificadoEn: t0);
      final ok2 = EstadoFuente<double>.datos(50, verificadoEn: t0);
      final mal = EstadoFuente<double>.error('fallo', ocurridoEn: t0);
      // La homónima en error manda: sin total afirmable,
      // aunque la otra esté verificada.
      expect(
          totalPorCobrarSiCompleto([
            CubetaPorCobrar('Fiados', ok),
            CubetaPorCobrar('Fiados', mal)
          ]),
          isNull);
      // Ambas verificadas: el total suma las dos.
      expect(
          totalPorCobrarSiCompleto([
            CubetaPorCobrar('Fiados', ok),
            CubetaPorCobrar('Fiados', ok2)
          ]),
          150);
    });
  });

  group('P-GES-44 papelera', () {
    test('confirmación con nombres o conteo honesto + ocultos contados', () {
      final txt = textoConfirmacionPapelera(
          nombresVisibles: ['A', 'B', 'C', 'D', 'E', 'F'], ocultosPorFiltro: 2);
      expect(txt, contains('1 más'));
      expect(txt, contains('2 ocultos por el filtro'));
    });
    test('lote revalidado justo antes de la transacción', () {
      expect(loteRevalidado(idsSeleccionados: [1, 2, 3], idsVivos: {2, 3}),
          [2, 3]);
    });
  });

  group('P-GES-45 cuentas por cobrar', () {
    test('identidad completa antes de cobrar', () {
      expect(identidadCompletaParaCobrar({'id': 5, 'nombre': 'Ana'}), isTrue);
      expect(identidadCompletaParaCobrar({'id': 0, 'nombre': 'Ana'}), isFalse);
      expect(identidadCompletaParaCobrar({'id': 5, 'nombre': ' '}), isFalse);
    });
    test('consecuencia del método escrita, CAMPO-15 nombrado', () {
      expect(consecuenciaMetodoCobro('efectivo'), contains('CAMPO-15'));
      expect(
          consecuenciaMetodoCobro('transferencia'), contains('cuenta del gym'));
    });
  });

  group('P-GES-46 congelaciones con datos reales', () {
    test('foto de decisión sin inventar fechas', () {
      final f = fotoDecisionCongelacion({});
      expect(f.desde, isNull);
      expect(f.diasDevolver, isNull);
      expect(f.pagadoHastaResultante, isNull);
    });
    test('rango y pagado_hasta actual → resultante', () {
      final f = fotoDecisionCongelacion({
        'desde': '2026-12-10',
        'hasta': '2026-12-16',
        'pagado_hasta': '2026-12-20',
      });
      expect(f.diasDevolver, 7);
      expect(f.pagadoHastaResultante, DateTime(2026, 12, 27));
    });
    test('cierre existe también con días materializados = 0', () {
      expect(puedeCerrarCongelacion(diasMaterializados: 0), isTrue);
    });
    test('«terminó ayer» solo si es verdad', () {
      expect(
          congelacionTerminoAyer(DateTime(2026, 12, 9),
              ahora: DateTime(2026, 12, 10)),
          isTrue);
      expect(
          congelacionTerminoAyer(DateTime(2026, 12, 1),
              ahora: DateTime(2026, 12, 10)),
          isFalse);
    });
  });

  group('P-GES-47 inscripción con venta', () {
    test('método normalizado en un sitio', () {
      expect(metodoNormalizadoVenta('Transferencia'), 'transferencia');
      expect(metodoNormalizadoVenta('efectivo'), 'efectivo');
    });
    test('apoyos al abrir con estado propio y error nombrado', () {
      final a = AperturaVentaInscripcion(
        permisos: EstadoFuente<bool>.datos(true, verificadoEn: t0),
        promo: EstadoFuente<bool>.error(StateError('x'), ocurridoEn: t0),
        stock: EstadoFuente<int>.datos(3, verificadoEn: t0),
      );
      expect(a.lista, isFalse);
      expect(a.apoyosEnError, ['promo']);
    });
    test('primario nombra acción e importe', () {
      expect(textoPrimarioVentaInscripcion(importe: 3000, moneda: 'CUP'),
          'Vender por 3000 CUP');
    });
  });
}
