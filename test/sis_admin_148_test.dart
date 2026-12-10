/// Gestión 1.48 · F-SIS (P-GES-73…85): contratos puros de
/// lib/sis_admin.dart. Incluye la MATRIZ del guardián de
/// Ajustes que pide P-GES-75.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/sis_admin.dart';

void main() {
  group('P-GES-73 roles con palabra completa', () {
    test('todos los roles tienen etiqueta y lo raro no se disfraza', () {
      expect(etiquetaRolCrudo('dueno'), 'Dueño');
      expect(etiquetaRolCrudo('admin'), 'Administrador');
      expect(etiquetaRolCrudo('entrenador'), 'Entrenador');
      expect(etiquetaRolCrudo('solo_lectura'), 'Solo lectura');
      expect(etiquetaRolCrudo('cualquiera'), 'Sin clasificar');
      expect(etiquetaRolCrudo(null), 'Sin clasificar');
      expect(etiquetaRolCrudo(''), 'Sin clasificar');
    });
    test('caché estricta: todo o error declarado', () {
      expect(parsearUsuariosCacheEstricto(null), isEmpty);
      expect(parsearUsuariosCacheEstricto('[{"username":"a"}]'),
          hasLength(1));
      expect(() => parsearUsuariosCacheEstricto('{roto'),
          throwsFormatException);
      expect(() => parsearUsuariosCacheEstricto('{"a":1}'),
          throwsFormatException);
      expect(() => parsearUsuariosCacheEstricto('[1]'),
          throwsFormatException);
    });
    test('pendientes de aplicar desde la cola', () {
      final p = usuariosPendientesDeAplicar([
        {
          'tipo': 'admin_usuario',
          'estado': 'pendiente',
          'payload': '{"username":"Ana"}'
        },
        {
          'tipo': 'admin_usuario',
          'estado': 'aplicada',
          'payload': '{"username":"Luis"}'
        },
        {'tipo': 'cobro', 'estado': 'pendiente', 'payload': '{}'},
      ]);
      expect(p, {'ana'});
    });
    test('credencial enmascarada nunca en claro', () {
      expect(contrasenaEnmascarada('secreto'), isNot(contains('secreto')));
      expect(contrasenaEnmascarada(''), '');
    });
  });

  group('P-GES-75 MATRIZ del guardián de Ajustes (fail-closed)', () {
    // Cada fila del catálogo × cada rol × sesión.
    for (final fila in catalogoAjustes) {
      for (final rol in RolSistema.values) {
        test('${fila.id} × $rol', () {
          final esperado = rol != RolSistema.desconocido &&
              fila.audiencia.contains(rol) &&
              (fila.id != 'importar_respaldo' || true);
          // Sin sesión, importar respaldo NUNCA (titular nº 1).
          final sinSesion = ajusteAccionable(
              rol: rol, idFila: fila.id, conSesion: false);
          if (fila.id == 'importar_respaldo') {
            expect(sinSesion, isFalse,
                reason: 'importar respaldo exige staff CON sesión');
          } else {
            expect(sinSesion, esperado);
          }
          final conSesion = ajusteAccionable(
              rol: rol, idFila: fila.id, conSesion: true);
          expect(conSesion, esperado);
        });
      }
    }
    test('rol desconocido = nada accionable, fila desconocida tampoco', () {
      for (final fila in catalogoAjustes) {
        expect(
            ajusteAccionable(
                rol: RolSistema.desconocido,
                idFila: fila.id,
                conSesion: true),
            isFalse);
      }
      expect(
          ajusteAccionable(
              rol: RolSistema.dueno, idFila: 'no_existe', conSesion: true),
          isFalse);
    });
    test('catálogo sin ids duplicados ni títulos fantasma', () {
      final ids = catalogoAjustes.map((f) => f.id).toSet();
      expect(ids.length, catalogoAjustes.length);
      for (final f in catalogoAjustes) {
        expect(f.titulo.trim(), isNotEmpty);
        expect(f.seccion.trim(), isNotEmpty);
      }
    });
  });

  group('P-GES-76 búsqueda por intención y perfil seguro', () {
    test('«seguridad» encuentra la sección Seguridad', () {
      final seg = catalogoAjustes
          .where((f) => f.seccion == 'Seguridad')
          .toList();
      expect(seg, isNotEmpty);
      for (final f in seg) {
        expect(filaAjusteCoincide(f, 'seguridad'), isTrue, reason: f.id);
      }
      expect(
          filaAjusteCoincide(filaAjustePorId('pin_rapido')!, 'clave'),
          isTrue);
      expect(
          filaAjusteCoincide(filaAjustePorId('exportar_respaldo')!, 'copia'),
          isTrue);
      expect(
          filaAjusteCoincide(filaAjustePorId('pin_rapido')!, 'nomina'),
          isFalse);
    });
    test('sin perfil cargado, ningún control editable se habilita', () {
      expect(controlesAjustesHabilitados(perfilCargado: false), isFalse);
      expect(controlesAjustesHabilitados(perfilCargado: true), isTrue);
    });
  });

  group('P-GES-77 interlocks de PIN', () {
    test('bloqueo automático: solo con PIN sano', () {
      expect(bloqueoAutomaticoActivable(pin: EstadoPin.sano), isTrue);
      expect(bloqueoAutomaticoActivable(pin: EstadoPin.sinPin), isFalse);
      expect(bloqueoAutomaticoActivable(pin: EstadoPin.danado), isFalse);
    });
    test('la reparación del dañado va por contraseña de la cuenta', () {
      expect(reparacionPinRequiereContrasena(pin: EstadoPin.danado), isTrue);
      expect(reparacionPinRequiereContrasena(pin: EstadoPin.sano), isFalse);
    });
    test('alcances reales de Datos', () {
      expect(alcanceLimpiarCache(huerfanas: 3), contains('huérfanas'));
      expect(alcanceResincronizarFotos, contains('TODAS'));
    });
  });

  group('P-GES-74 panel/diagnóstico/bajada/invitados', () {
    test('conteo fallido = «No se pudo contar», nunca 0', () {
      expect(textoConteoPendientes(null), 'No se pudo contar');
      expect(textoConteoPendientes(0), '0');
    });
    test('bajar todo deshabilitado sin conteo fiable', () {
      expect(bajarTodoHabilitado(pendientes: null), isFalse);
      expect(bajarTodoHabilitado(pendientes: 0), isTrue);
    });
    test('invitados frecuentes solo cargan para el dueño', () {
      expect(cargarCandidatosInvitadosFrecuentes(esDueno: false), isFalse);
      expect(cargarCandidatosInvitadosFrecuentes(esDueno: true), isTrue);
    });
  });

  group('P-GES-78/79 comunidad y versiones', () {
    test('badge derivado de la lista cargada', () {
      expect(badgeReportesComunidad(null), isNull);
      expect(badgeReportesComunidad([1, 2, 3]), 3);
    });
    test('activar fase exige flota con datos', () {
      expect(activarFaseHabilitado(flota: EstadoFlota.datos), isTrue);
      expect(activarFaseHabilitado(flota: EstadoFlota.error), isFalse);
      expect(activarFaseHabilitado(flota: EstadoFlota.cargando), isFalse);
    });
    test('éxito de release solo si la recarga lo confirma', () {
      expect(
          exitoReleaseConfirmado(releaseId: 'r1', faseEsperada: 'activa', listaRecargada: [
            {'id': 'r1', 'fase': 'borrador'}
          ]),
          isFalse);
      expect(
          exitoReleaseConfirmado(releaseId: 'r1', faseEsperada: 'activa', listaRecargada: [
            {'id': 'r1', 'fase': 'activa'}
          ]),
          isTrue);
    });
  });

  group('P-GES-80 pilares y puertas', () {
    test('solo lectura: solo «Referencia», sin Caja ni nómina', () {
      expect(pestanasNegocioPorRol(RolSistema.soloLectura), ['referencia']);
      expect(destinosReferenciaSoloLectura,
          ['Horario', 'Info pública', 'Novedades']);
    });
    test('pestaña siempre válida para el rol', () {
      expect(pestanaNegocioValida(RolSistema.soloLectura, 'caja'),
          'referencia');
      expect(pestanaNegocioValida(RolSistema.dueno, 'caja'), 'caja');
      expect(pestanaNegocioValida(RolSistema.desconocido, 'caja'), isNull);
    });
    test('puerta de tres desenlaces: sin-comprobar no abre', () {
      expect(desenlacePuerta(permisoComprobado: null),
          DesenlacePuerta.sinComprobar);
      expect(puertaAbre(desenlacePuerta(permisoComprobado: null)), isFalse);
      expect(puertaAbre(desenlacePuerta(permisoComprobado: true)), isTrue);
      expect(puertaAbre(desenlacePuerta(permisoComprobado: false)), isFalse);
    });
  });

  group('P-GES-81 actividad y auditorías', () {
    test('parser único de importes', () {
      expect(parsearImporteActividad(1500), 1500.0);
      expect(parsearImporteActividad('1.500'), 1500.0);
      expect(parsearImporteActividad('1.500,50'), 1500.50);
      expect(parsearImporteActividad('basura'), isNull);
      expect(parsearImporteActividad(null), isNull);
    });
    test('huella con id vacío jamás suprime casos ajenos', () {
      expect(claveCasoAuditoria(tipo: 'x', id: ''), isNull);
      expect(claveCasoAuditoria(tipo: 'x', id: '  '), isNull);
      expect(claveCasoAuditoria(tipo: 'x', id: '7'), 'x|7');
    });
    test('badge con un solo significado y línea base', () {
      expect(badgeActividad(necesitanRevision: 5, lineaBase: 2), 3);
      expect(badgeActividad(necesitanRevision: 1, lineaBase: 2), 0);
    });
  });

  group('P-GES-82 login', () {
    test('clasificador único con palabra', () {
      expect(palabraErrorLogin('timeout'), contains('tardó'));
      expect(palabraErrorLogin('invalid credentials'), contains('incorrectos'));
      expect(palabraErrorLogin('otra cosa'), contains('No se pudo entrar'));
    });
    test('trabajo pendiente', () {
      expect(hayTrabajoPendiente(opsVivas: 0, fotosSinSubir: 0), isFalse);
      expect(hayTrabajoPendiente(opsVivas: 1, fotosSinSubir: 0), isTrue);
    });
  });

  group('P-GES-83/84 fotos y espejo', () {
    test('copia gestionada con nombre único por fila e intento', () {
      final a = nombreCopiaGestionada(
          filaId: 'c/1', extension: 'jpg', sufijoUnico: 'u1');
      final b = nombreCopiaGestionada(
          filaId: 'c/1', extension: 'jpg', sufijoUnico: 'u2');
      expect(a, isNot(b));
      expect(a, startsWith('foto_c_1_'));
    });
    test('foto recuperada fail-closed', () {
      expect(fotoRecuperadaAceptable(validacionOk: false), isFalse);
      expect(fotoRecuperadaAceptable(validacionOk: true), isTrue);
    });
    test('rescate comparado con lo que había', () {
      expect(
          resultadoRescateEspejo(clientesPrevios: 10, clientesTrasRescate: null),
          ResultadoRescate.indeterminado);
      expect(
          resultadoRescateEspejo(clientesPrevios: 10, clientesTrasRescate: 0),
          ResultadoRescate.vacio);
      expect(
          resultadoRescateEspejo(clientesPrevios: 10, clientesTrasRescate: 4),
          ResultadoRescate.parcial);
      expect(
          resultadoRescateEspejo(clientesPrevios: 10, clientesTrasRescate: 10),
          ResultadoRescate.completo);
      expect(palabraRescate(ResultadoRescate.vacio, previos: 10),
          contains('10'));
    });
  });

  group('P-GES-85 candados y recogida', () {
    test('palabra honesta del candado encolado', () {
      expect(palabraCandado(ResultadoCandado.encolada),
          'Encendido en este teléfono · por subir');
    });
    test('guarda contra candado duplicado vigente/encolado', () {
      expect(
          candadoDuplicado(identidadDominio: 'tg:1', candadosExistentes: [
            {'identidad': 'tg:1', 'vigente': true}
          ]),
          isTrue);
      expect(
          candadoDuplicado(identidadDominio: 'tg:2', candadosExistentes: [
            {'identidad': 'tg:1', 'vigente': true}
          ]),
          isFalse);
      expect(
          candadoDuplicado(identidadDominio: '', candadosExistentes: const []),
          isFalse);
    });
    test('recogida: autor > 0 y uuid real, nunca «null»', () {
      expect(validarPayloadRecogida(autorId: 0, opUuid: 'abc'), isNotNull);
      expect(validarPayloadRecogida(autorId: 5, opUuid: 'null'), isNotNull);
      expect(validarPayloadRecogida(autorId: 5, opUuid: ''), isNotNull);
      expect(validarPayloadRecogida(autorId: 5, opUuid: 'uuid-real'), isNull);
    });
    test('consecuencia calculada de la recogida', () {
      expect(consecuenciaRecogida(pendiente: 100, recogido: 100),
          'Cubre el pendiente');
      expect(consecuenciaRecogida(pendiente: 100, recogido: 130),
          contains('anticipados'));
      expect(consecuenciaRecogida(pendiente: 100, recogido: 40),
          contains('pendiente'));
    });
  });
}
