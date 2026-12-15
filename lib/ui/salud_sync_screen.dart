/// Pantalla «Salud de la sincronización» (1.28, M1-C3).
///
/// Reúne en UN sitio lo que antes vivía repartido entre el
/// Diagnóstico, los teléfonos y las metas sueltas: el
/// estado de la autocura (manifiesto), la copia automática
/// semanal, los teléfonos del staff y el semáforo de las
/// 39 tablas espejo. El Diagnóstico técnico de siempre
/// queda enlazado al final, sin cambios.
///
/// Solo el dueño: enseña conteos de todas las tablas y el
/// estado de otros teléfonos (misma guarda que el
/// Diagnóstico).
library;

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../app_log.dart';
import '../auth.dart';
import '../errores_sync.dart';
import '../salud_sync.dart';
import '../sync.dart';
import '../tiempo.dart';
import '../ultimo_sync.dart';
import 'admin_secciones.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'plantilla_sistema.dart';
import 'reparar_sync_screen.dart';
import 'skeleton.dart';

/// 1.29 (Oleada 6, D-16): el aviso de estado general de
/// la pantalla, en el lenguaje de estados de la casa
/// (AvisoEstado: fondo sólido + icono + palabra, nunca
/// solo color). PURO: el estado sale de estadoSaludSync
/// y el texto lo nombra sin rodeos.
/// F3B-28: el estado de salud, calculado UNA vez y
/// compartido por el veredicto (nivel 1) y la siguiente
/// acción (nivel 2) de la plantilla de sistema: las dos
/// lecturas nunca se contradicen porque salen del mismo
/// cálculo. Puro.
EstadoSaludSync estadoDeSaludSync(SaludSyncDatos d) => estadoSaludSync(
      pendientes: d.pendientes,
      fallidas: d.fallidas,
      hayTablasEnRojo: d.tablas.any((t) => t.estado == SemaforoTabla.rojo),
      trabajoFueraCola: d.trabajoFueraCola,
      // 1.39 (G15-02 + GS-07 nº 6): divergentes, atrasadas
      // y sin leer también vetan el «Todo subió». Con el
      // manifiesto sin leer, su conteo de divergentes no
      // es un hecho: manda el «sin verificar».
      divergentes: d.manifiestoSinLeer ? 0 : d.divergentes,
      hayTablasAtrasadas:
          d.tablas.any((t) => t.estado == SemaforoTabla.ambar),
      hayTablasSinLeer:
          d.tablas.any((t) => t.estado == SemaforoTabla.sinLeer) ||
              d.sinVerificar.isNotEmpty,
      manifiestoSinLeer: d.manifiestoSinLeer,
      // 1.39 (GD-02): la descomposición manda — lo
      // rutinario pendiente ya no compone «fallo».
      fallosFueraCola: d.fallosFueraCola,
      pendientesRutinariosFueraCola: d.pendientesRutinariosFueraCola,
    );

/// F3B-28: la siguiente acción ÚNICA de Salud (nivel 2
/// de la plantilla): con fallo se va a Reparar; con
/// cambios, atraso o sin verificar se comprueba; al día
/// no hay acción y el bloque ni se pinta. Pura.
enum AccionSiguienteSalud { ninguna, comprobar, reparar }

AccionSiguienteSalud accionSiguienteSaludSync(SaludSyncDatos d) {
  switch (estadoDeSaludSync(d)) {
    case EstadoSaludSync.todoSubio:
      return AccionSiguienteSalud.ninguna;
    case EstadoSaludSync.fallo:
      return AccionSiguienteSalud.reparar;
    case EstadoSaludSync.quedanCambios:
    case EstadoSaludSync.atrasado:
    case EstadoSaludSync.sinVerificar:
      return AccionSiguienteSalud.comprobar;
  }
}

({TipoAviso tipo, String texto}) avisoSaludSyncDe(SaludSyncDatos d) {
  final estado = estadoDeSaludSync(d);
  switch (estado) {
    case EstadoSaludSync.todoSubio:
      return (
        tipo: TipoAviso.exito,
        texto: 'Todo subió: este teléfono está al día.',
      );
    case EstadoSaludSync.quedanCambios:
      final partesCambios = <String>[
        if ((d.pendientes ?? 0) > 0)
          '${d.pendientes} '
              '${d.pendientes == 1 ? 'operación' : 'operaciones'} '
              'en la cola de este teléfono',
        if ((d.pendientesRutinariosFueraCola ?? 0) > 0)
          '${d.pendientesRutinariosFueraCola} '
              '${d.pendientesRutinariosFueraCola == 1 ? 'foto o comprobante esperando' : 'fotos o comprobantes esperando'} '
              'su turno de subida',
      ];
      return (
        tipo: TipoAviso.aviso,
        texto: 'Quedan cambios por subir: '
            '${partesCambios.join(' y ')}.',
      );
    case EstadoSaludSync.sinVerificar:
      // SYNC-12 (1.35): la cola no se pudo leer — el aviso
      // lo declara en vez del «Todo subió» que el catch
      // componía con 0/0 fingidos.
      return (
        tipo: TipoAviso.aviso,
        texto: 'Sin verificar: no se pudo leer la cola de '
            'sincronización de este teléfono. Revisa el '
            'semáforo de abajo.',
      );
    case EstadoSaludSync.atrasado:
      return (
        tipo: TipoAviso.aviso,
        texto: 'Hay tablas atrasadas: este teléfono aún no '
            'bajó todo lo del servidor. Revisa el semáforo '
            'de abajo.',
      );
    case EstadoSaludSync.fallo:
      // 1.39 (GD-02): el texto de fallo cuenta SOLO los
      // fallos (con la descomposición cuando la foto la
      // trae) y sin la jerga «fuera de la cola».
      final fallosTexto = d.fallosFueraCola ?? d.trabajoFueraCola;
      final partes = <String>[
        if ((d.fallidas ?? 0) > 0)
          '${d.fallidas} '
              '${d.fallidas == 1 ? 'operación falló' : 'operaciones fallaron'} '
              'o esperan decisión',
        if ((fallosTexto ?? 0) > 0)
          'quedan $fallosTexto '
              '${fallosTexto == 1 ? 'elemento' : 'elementos'} '
              'por atender',
        if (!d.manifiestoSinLeer && d.divergentes > 0)
          '${d.divergentes} '
              '${d.divergentes == 1 ? 'tabla no coincide' : 'tablas no coinciden'} '
              'con el servidor',
        if (d.tablas.any((t) => t.estado == SemaforoTabla.rojo))
          'hay tablas en rojo en el semáforo',
      ];
      return (
        tipo: TipoAviso.error,
        texto: 'Falló la sincronización: ${partes.join(' y ')}. '
            'Revisa la cola y el semáforo de abajo.',
      );
  }
}

/// Yunque Exhaustivo 1.35 (S-02): el veredicto de
/// «Comprobar ahora», PURO. La re-descarga de las tablas
/// desfasadas SOLO se afirma si la corrida que debía
/// hacerla corrió de verdad y no terminó en error (la
/// misma exigencia que el Centro aplica con `res.corrio`):
/// si no corrió, fue cortada o falló, el mensaje dice la
/// verdad — hay tablas desfasadas y la re-descarga NO se
/// completó — y el chip no es de éxito.
({String texto, SignificadoChip significado}) mensajeComprobacionSalud({
  required int divergentes,
  SyncResultado? redescarga,
}) {
  if (divergentes < 0) {
    return (
      texto: 'La comprobación no pudo completarse. '
          'Inténtalo de nuevo.',
      significado: SignificadoChip.error,
    );
  }
  if (divergentes == 0) {
    return (
      texto: 'Comprobación completa: todo coincide',
      significado: SignificadoChip.exito,
    );
  }
  final sustantivo = divergentes == 1 ? 'tabla desfasada' : 'tablas desfasadas';
  final errorRedescarga = redescarga?.error;
  final redescargo = redescarga != null &&
      redescarga.corrio &&
      !redescarga.cortadoPorLock &&
      (errorRedescarga == null || errorRedescarga.isEmpty);
  if (redescargo) {
    return (
      texto: 'Se re-descargaron $divergentes $sustantivo',
      significado: SignificadoChip.exito,
    );
  }
  return (
    texto: 'Hay $divergentes $sustantivo, pero la '
        're-descarga no se completó: la sincronización '
        'lo reintentará sola',
    significado: SignificadoChip.alerta,
  );
}

class SaludSyncScreen extends StatefulWidget {
  const SaludSyncScreen({super.key});

  @override
  State<SaludSyncScreen> createState() => _SaludSyncScreenState();
}

class _SaludSyncScreenState extends State<SaludSyncScreen> {
  bool _cargando = true;
  bool _comprobando = false;
  // F2E-20: exportar con estado ocupado (doble toque =
  // dos comparticiones).
  bool _exportandoBitacora = false;
  bool _errorCarga = false;
  SaludSyncDatos? _datos;
  // P-GES-13 (1.48): single-flight con generación y
  // último dato bueno: un fallo de recarga se pinta
  // SOBRE los datos (con su hora), nunca los sustituye
  // por la pantalla de error.
  Future<void>? _cargaEnVuelo;
  int _generacionCarga = 0;
  DateTime? _horaErrorCarga;

  @override
  void initState() {
    super.initState();
    // 1.49 (A1-20·d): un no-dueño solo ve «Solo el dueño» en
    // el build: cargar para él era trabajo invisible y sin
    // efecto (el resultado jamás se le enseña).
    if (AuthService().isOwner) _cargar();
  }

  Future<void> _cargar() {
    return _cargaEnVuelo ??= _cargarInterno().whenComplete(() {
      _cargaEnVuelo = null;
    });
  }

  Future<void> _cargarInterno() async {
    final generacion = ++_generacionCarga;
    // 1.36 (136-897): la lectura de salud puede FALLAR (BD
    // cerrada a mitad de arranque, meta ilegible): sin este
    // try/catch la excepción se perdía y la pantalla se
    // quedaba en «Leyendo la salud del sync…» para siempre,
    // sin error ni salida. Ahora el fallo se pinta como
    // error con reintento, como manda el patrón de la casa.
    try {
      final d = await cargarSaludSync();
      if (!mounted || generacion != _generacionCarga) return;
      setState(() {
        _datos = d;
        _errorCarga = false;
        _cargando = false;
      });
    } catch (_) {
      if (!mounted || generacion != _generacionCarga) return;
      setState(() {
        // Con dato bueno previo, el error va SOBRE los
        // datos (la pantalla lo pinta como aviso con su
        // hora); sin dato, manda la pantalla de error.
        _errorCarga = true;
        _horaErrorCarga = ahoraHabana();
        _cargando = false;
      });
    }
  }

  // S-03: delega en la pura de salud_sync — con la
  // lectura fallida dice «sin verificar», no «nunca».
  String _fmtFechaHora(DateTime? dt, {bool sinLeer = false}) =>
      textoFechaSaludSync(dt, sinLeer: sinLeer);

  Future<void> _comprobarAhora() async {
    // 1.50 (A1-23·d): guarda SÍNCRONA previa — un doble
    // toque antes del rebuild ya no duplica manifiesto +
    // run(forzar:true); el single-flight del manifiesto
    // solo mitigaba una parte.
    if (_comprobando) return;
    setState(() => _comprobando = true);
    var divergentes = -1;
    try {
      divergentes = await SyncEngine.instance.comprobarManifiestoAhora();
    } catch (_) {}
    // Si hay tablas desfasadas, la sincronización consume
    // las banderas y las re-descarga ahora mismo.
    // S-02: el resultado de esa corrida se CAPTURA — sin
    // él no se puede afirmar que la re-descarga ocurrió.
    SyncResultado? redescarga;
    if (divergentes > 0) {
      try {
        redescarga = await SyncEngine.instance.run(forzar: true);
      } catch (_) {
        redescarga = null;
      }
    }
    if (!mounted) return;
    setState(() => _comprobando = false);
    final veredicto = mensajeComprobacionSalud(
        divergentes: divergentes, redescarga: redescarga);
    mostrarSnack(
      context,
      veredicto.texto,
      significado: veredicto.significado,
    );
    await _cargar();
  }

  Future<void> _exportarBitacora() async {
    if (_exportandoBitacora) return;
    setState(() => _exportandoBitacora = true);
    try {
      final (path, _) = await AppLog.exportar();
      await Share.shareXFiles([XFile(path)], text: 'Bitácora Iron Body Gym');
    } catch (_) {
      if (mounted) {
        mostrarSnack(context, 'No se pudo exportar la bitácora',
            significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) setState(() => _exportandoBitacora = false);
    }
  }

  /// (1.36 H-B4 136-898) etiqueta del grupo de tablas por estado.
  String _etiquetaGrupoTablas(SemaforoTabla s) {
    switch (s) {
      case SemaforoTabla.verde:
        return 'Al día';
      case SemaforoTabla.ambar:
        return 'Con avisos';
      case SemaforoTabla.rojo:
        return 'Con fallos';
      case SemaforoTabla.gris:
        return 'Vacías';
      case SemaforoTabla.sinLeer:
        return 'Sin leer';
    }
  }

  Color _colorSemaforo(SemaforoTabla s) {
    switch (s) {
      case SemaforoTabla.verde:
        return AppColores.exito;
      case SemaforoTabla.ambar:
        return AppColores.alerta;
      case SemaforoTabla.rojo:
        return AppColores.error;
      case SemaforoTabla.gris:
        return AppColores.textoSecundario(context);
      case SemaforoTabla.sinLeer:
        // SYNC-12: la familia gris de los «no se sabe», con
        // su nota propia («No se pudo leer…») que lo
        // distingue del gris «nunca bajó».
        return AppColores.textoSecundario(context);
    }
  }

  String _textoTelefono(EstadoSyncTelefono e) {
    switch (e) {
      case EstadoSyncTelefono.alDia:
        return 'Al día';
      case EstadoSyncTelefono.atrasado:
        return 'Atrasado en turno';
      case EstadoSyncTelefono.inactivo:
        return 'Más de 24 h sin sincronizar';
      case EstadoSyncTelefono.sinRegistro:
        return 'Nunca sincronizó';
      case EstadoSyncTelefono.sinVerificar:
        return 'Sin verificar';
      case EstadoSyncTelefono.registroInvalido:
        // 1.51 (A1-24·d): pintado PROPIO del registro
        // presente pero corrupto — ni «Nunca sincronizó»
        // ni «Sin verificar».
        return 'Registro no válido';
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      return Scaffold(
          appBar: appBarIron( 'Salud de la sincronización'),
          // (1.36 H-B4 136-898) aviso de la casa, con motivo.
          body: const EstadoVacio(
            icono: Icons.health_and_safety_rounded,
            titulo: 'Solo el dueño',
            subtitulo: 'La salud de la sincronización enseña el '
                'estado interno del espejo y de la cola: solo la '
                've el dueño.',
          ));
    }
    final d = _datos;
    return Scaffold(
      appBar: appBarIron( 'Salud de la sincronización'),
      body: _cargando
          // 1.50 (B7-05): esqueleto con la forma de la pantalla
          // (UI-09), no el spinner de cuerpo entero; y la
          // palabra es «sincronización», no «sync».
          ? const SkeletonSaludSync()
          : (_errorCarga && d == null) || d == null
              ? EstadoError(
                  titulo: 'No se pudo leer la salud de la sincronización',
                  detalle: 'La lectura local falló. La '
                      'sincronización no se ha tocado: vuelve a '
                      'intentarlo.',
                  onReintentar: () {
                    setState(() => _cargando = true);
                    _cargar();
                  },
                )
              : RefrescoIron(
                  onRefresh: _cargar,
                  child: ListView(
                    padding: const EdgeInsets.all(AppEspacio.lg),
                    children: [
                      // P-GES-13: el fallo de la última recarga
                      // se pinta SOBRE los datos buenos, con su
                      // hora — la foto vieja se conserva y se
                      // dice de cuándo es.
                      if (_errorCarga) ...[
                        AvisoEstado(
                          tipo: TipoAviso.error,
                          texto: 'La última recarga falló'
                              '${_horaErrorCarga == null ? '' : ' a las '
                                  '${_horaErrorCarga!.hour.toString().padLeft(2, '0')}:'
                                  '${_horaErrorCarga!.minute.toString().padLeft(2, '0')}'}'
                              ': se conserva la foto anterior'
                              '${d.cargadoEn == null ? '' : ' de las '
                                  '${d.cargadoEn!.hour.toString().padLeft(2, '0')}:'
                                  '${d.cargadoEn!.minute.toString().padLeft(2, '0')}'}'
                              '.',
                          // 1.50 (B7-08): acción VISIBLE de
                          // 48 dp en el propio aviso, como en
                          // sus hermanas — antes solo decía
                          // «Tira para reintentar» sin botón.
                          acciones: [
                            TextButton(
                              onPressed: () {
                                setState(() => _cargando = true);
                                _cargar();
                              },
                              style: TextButton.styleFrom(
                                  minimumSize: const Size(0, 48)),
                              child: const Text('Reintentar'),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppEspacio.md),
                      ],
                      // 1.50 (B7-08): con error de recarga, la
                      // línea «Foto de las …» no se repite bajo
                      // el aviso: la banda ya trae esa hora.
                      if (d.cargadoEn != null && !_errorCarga) ...[
                        Text(
                          'Foto de las '
                          '${d.cargadoEn!.hour.toString().padLeft(2, '0')}:'
                          '${d.cargadoEn!.minute.toString().padLeft(2, '0')}'
                          ' — todas las secciones leen de esta foto.',
                          style: AppTexto.minuscula.copyWith(
                              color: AppColores.textoSecundario(context)),
                        ),
                        const SizedBox(height: AppEspacio.sm),
                      ],
                      // D-16: el estado general, dicho en el
                      // lenguaje de estados de la casa antes
                      // que el detalle por secciones.
                      Builder(builder: (context) {
                        final aviso = avisoSaludSyncDe(d);
                        return AvisoEstado(
                            tipo: aviso.tipo, texto: aviso.texto);
                      }),
                      // 1.51 (SYNC-OPT-01 reducida): afloramiento
                      // de las 'enviada' atrapadas (>24 h sin
                      // que ningún ciclo las degrade: el
                      // servidor las mantiene «pendiente»).
                      // Solo lectura: se listan con uuid y
                      // edad para inspección del puente; la
                      // app no las reenvía ni las cancela.
                      if (d.enviadasAtascadas.isNotEmpty) ...[
                        const SizedBox(height: AppEspacio.md),
                        AvisoEstado(
                          tipo: TipoAviso.aviso,
                          texto: 'Hay '
                              '${d.enviadasAtascadas.length} '
                              '${d.enviadasAtascadas.length == 1 ? 'operación enviada' : 'operaciones enviadas'} '
                              'que el servidor lleva más de un '
                              'día sin confirmar. No se reenvían '
                              'ni se cancelan solas: el servidor '
                              'aún las está procesando. Si el '
                              'atasco sigue, pasa estos códigos '
                              'a soporte:\n'
                              '${d.enviadasAtascadas.map((e) => '· ${e.uuid}'
                                  '${e.edad == null ? ' (sin fecha de envío legible)' : ' — hace ${e.edad!.inDays > 0 ? '${e.edad!.inDays} d' : '${e.edad!.inHours} h'}'}'
                              ).join('\n')}',
                        ),
                      ],
                      // F3B-28 (nivel 2): «tu siguiente
                      // acción» — cero o UNA primaria según
                      // el mismo estado del veredicto. Al
                      // día no se pinta nada.
                      Builder(builder: (context) {
                        final accion = accionSiguienteSaludSync(d);
                        if (accion == AccionSiguienteSalud.ninguna) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding:
                              const EdgeInsets.only(top: AppEspacio.md),
                          child: accion == AccionSiguienteSalud.reparar
                              ? AccionSiguienteSistema(
                                  icono: Icons.build_rounded,
                                  etiqueta: 'Ir a reparar',
                                  onAccion: () => Navigator.of(context)
                                      .push(RutaIron(
                                          builder: (_) =>
                                              const RepararSyncScreen()))
                                      .then((_) => _cargar()),
                                )
                              : AccionSiguienteSistema(
                                  icono: Icons.fact_check_rounded,
                                  etiqueta: _comprobando
                                      ? 'Comprobando…'
                                      : 'Comprobar ahora',
                                  onAccion:
                                      _comprobando ? null : _comprobarAhora,
                                ),
                        );
                      }),
                      const SizedBox(height: AppEspacio.lg),
                      seccionAdmin(
                          context, Icons.fact_check_rounded, 'Autocura', [
                        filaAdmin(
                            context,
                            null,
                            'Última comprobación',
                            _fmtFechaHora(d.chequeoEn,
                                sinLeer: d.manifiestoSinLeer)),
                        filaAdmin(
                            context,
                            null,
                            'Última completa',
                            _fmtFechaHora(d.completaEn,
                                sinLeer: d.manifiestoSinLeer)),
                        // F2E-21: las filas en cero no se
                        // pintan en la tarjeta permanente.
                        if (d.divergentes > 0)
                          filaAdmin(context, null, 'Tablas divergentes',
                              '${d.divergentes}',
                              negrita: true),
                        // 1.36 (136-142, C-3): el estado de la
                        // autocura dicho en una línea HONESTA:
                        // «divergente» (hay tablas que no cuadran)
                        // es lo único que se pinta en rojo; el
                        // ESTALE («sin verificar desde hace
                        // mucho», con su fecha) va en alerta, no
                        // en rojo — el campo lo veía todo rojo
                        // con 0 tablas divergentes.
                        Builder(builder: (context) {
                          final estAutocura = estadoAutocura(
                              completaEn: d.completaEn,
                              divergentes: d.divergentes,
                              ahora: ahoraHabana(),
                              sinLeer: d.manifiestoSinLeer);
                          return Text(
                            textoEstadoAutocura(
                                completaEn: d.completaEn,
                                divergentes: d.divergentes,
                                ahora: ahoraHabana(),
                                sinLeer: d.manifiestoSinLeer),
                            style: AppTexto.secundario.copyWith(
                                color: estAutocura == EstadoAutocura.divergente
                                    ? AppColores.error
                                    : estAutocura == EstadoAutocura.estale
                                        ? AppColores.alertaOscuro
                                        : AppColores.textoSecundario(context)),
                          );
                        }),
                        // F2E-21: fuera la tautología
                        // «Sin verificar: sin verificar» y la
                        // fila en cero.
                        if (d.manifiestoSinLeer ||
                            d.sinVerificar.isNotEmpty)
                          filaAdmin(
                              context,
                              null,
                              'Tablas sin verificar',
                              d.manifiestoSinLeer
                                  ? 'no se pudieron leer'
                                  : '${d.sinVerificar.length}',
                              negrita: true),
                        // Yunque 3 (K1-4): el modo de diario
                        // efectivo de la BD (meta que LocalDb deja
                        // en cada apertura) por fin tiene lector:
                        // se pinta como dato de la foto y, si no es
                        // 'wal', como aviso con su consecuencia.
                        filaAdmin(
                            context,
                            null,
                            // F2E-21: fuera la jerga «(BD)»
                            // y el valor crudo «wal».
                            'Diario de la base de datos',
                            d.modoDiarioSinLeer
                                ? 'no se pudo leer'
                                : d.modoDiarioEfectivo.isEmpty
                                    ? '—'
                                    : d.modoDiarioEfectivo == 'wal'
                                        ? 'continuo (el recomendado)'
                                        : d.modoDiarioEfectivo,
                            negrita: modoDiarioAnomalo(d.modoDiarioEfectivo)),
                        if (avisoModoDiario(d.modoDiarioEfectivo)
                            case final avisoDiario?)
                          Text(
                            avisoDiario,
                            style: AppTexto.secundario
                                .copyWith(
                                    color: AppColores.errorTexto(context)),
                          ),
                        const SizedBox(height: AppEspacio.xs),
                        // (1.36 H-B4 136-898) qué hace el botón.
                        const Text(
                          '«Comprobar ahora» fuerza una comprobación '
                          'completa contra el servidor y, si hay tablas '
                          'desfasadas, sincroniza y las re-descarga.',
                          style: AppTexto.secundario,
                        ),
                        // F3B-28: los botones de esta
                        // sección subieron de nivel — la
                        // acción que toca vive en «Tu
                        // siguiente acción» (nivel 2) y
                        // exportar la bitácora en el
                        // detalle técnico plegado (nivel
                        // 4): aquí quedan los DATOS de la
                        // autocura, sin botones que
                        // compitan con la primaria.
                      ]),
                      seccionAdmin(
                          context, Icons.backup_rounded, 'Copia automática', [
                        filaAdmin(
                            context,
                            null,
                            'Última copia',
                            _fmtFechaHora(d.copiaUltima,
                                sinLeer: d.copiaSinLeer)),
                        if (d.copiaSinLeer)
                          Text(
                            'Sin verificar: no se pudo leer el '
                            'estado de la copia automática.',
                            style: AppTexto.secundario
                                .copyWith(color: AppColores.alertaOscuro),
                          )
                        else if (d.copiaError.isNotEmpty)
                          Text(
                            // Fase 1 (SYNC-10): el error guardado
                            // de la copia es la excepción cruda;
                            // pasa por el traductor de diagnóstico
                            // de la casa, como las notas de tabla
                            // de esta misma pantalla.
                            'La última copia automática falló: '
                            '${resumenErrorDiagnostico(d.copiaError)}',
                            style: AppTexto.secundario
                                .copyWith(color: AppColores.error),
                          )
                        else
                          const Text(
                            'Se hace sola cada semana tras una '
                            'sincronización buena.',
                            style: AppTexto.secundario,
                          ),
                      ]),
                      // S-03: con la lectura fallida la sección
                      // no desaparece: pinta «Sin verificar».
                      if (mostrarSeccionTelefonosSalud(
                          cantidadTelefonos: d.telefonos.length,
                          telefonosSinLeer: d.telefonosSinLeer))
                        seccionAdmin(
                            context, Icons.phone_android_rounded, 'Teléfonos', [
                          if (d.telefonosSinLeer)
                            filaAdmin(context, null, 'Estado de los teléfonos',
                                'sin verificar',
                                negrita: true),
                          for (final t in d.telefonos)
                            filaAdmin(
                              context,
                              null,
                              '${t.fila?['nombre'] ?? 'Teléfono ${t.telegramId ?? ''}'}'
                              '${t.enTurno ? ' (en turno)' : ''}',
                              _textoTelefono(t.estado),
                              negrita: t.estado ==
                                      EstadoSyncTelefono.atrasado ||
                                  t.estado == EstadoSyncTelefono.sinRegistro ||
                                  t.estado ==
                                      EstadoSyncTelefono.registroInvalido,
                            ),
                        ]),
                      // 1.50 (B7-09): sin tablas la sección NO
                      // desaparece (se leía como «todo bien»):
                      // se pinta distinguiendo vacío de «sin
                      // verificar» con los campos que ya trae
                      // la foto (manifiestoSinLeer/sinVerificar).
                      if (d.tablas.isEmpty)
                        seccionAdmin(context, Icons.table_chart_rounded,
                          'Tablas', [
                        if (d.manifiestoSinLeer || d.sinVerificar.isNotEmpty)
                          filaAdmin(context, null, 'Estado de las tablas',
                              'sin verificar',
                              negrita: true)
                        else
                          const Text(
                            'Sin tablas que enseñar: el manifiesto '
                            'vino vacío.',
                            style: AppTexto.secundario,
                          ),
                      ])
                      else
                        seccionAdmin(context, Icons.table_chart_rounded,
                          'Tablas (${d.tablas.length})', [
                        // (1.36 H-B4 136-898) plegadas por estado:
                        // primero las que necesitan atención.
                        for (final grupo in SemaforoTabla.values)
                          if (d.tablas.any((t) => t.estado == grupo))
                            ExpansionTile(
                              initiallyExpanded: grupo == SemaforoTabla.rojo ||
                                  grupo == SemaforoTabla.ambar ||
                                  grupo == SemaforoTabla.sinLeer,
                              title: Text(
                                '${_etiquetaGrupoTablas(grupo)} · ${d.tablas.where((t) => t.estado == grupo).length}',
                                style: AppTexto.cuerpo,
                              ),
                              children: [
                                for (final t in d.tablas)
                                  if (t.estado == grupo)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                          bottom: AppEspacio.sm),
                                      // 1.33 (coherencia de sync, §7.6): la
                                      // fila pasa a DOS PISOS — el nombre a
                                      // ancho completo en su línea y la nota
                                      // debajo, a ancho completo. El Row
                                      // anterior (nombre en Expanded + nota
                                      // sin Flexible al lado) dejaba el
                                      // nombre a 0,0 px en cuanto la nota
                                      // era larga (el wm_err crudo): un
                                      // carácter por línea, como en la
                                      // captura de Jc. Solo cambia la
                                      // estructura: punto, estilos y colores
                                      // son los mismos.
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Container(
                                                width: 12,
                                                height: 12,
                                                decoration: BoxDecoration(
                                                  // F2E-21: «sin
                                                  // leer» se distingue
                                                  // de «vacía» también
                                                  // por la forma: punto
                                                  // hueco, no el mismo
                                                  // gris relleno.
                                                  color: t.estado ==
                                                          SemaforoTabla
                                                              .sinLeer
                                                      ? Colors.transparent
                                                      : _colorSemaforo(
                                                          t.estado),
                                                  border: t.estado ==
                                                          SemaforoTabla
                                                              .sinLeer
                                                      ? Border.all(
                                                          color: AppColores
                                                              .textoSecundario(
                                                                  context),
                                                          width: 2)
                                                      : null,
                                                  shape: BoxShape.circle,
                                                ),
                                              ),
                                              const SizedBox(
                                                  width: AppEspacio.sm),
                                              Expanded(
                                                child: Text(t.nombre,
                                                    style: AppTexto.cuerpo),
                                              ),
                                            ],
                                          ),
                                          Padding(
                                            padding: const EdgeInsets.only(
                                                left: 12 + AppEspacio.sm,
                                                top: 2),
                                            child: Text(t.nota,
                                                style: t.estado ==
                                                        SemaforoTabla.rojo
                                                    ? AppTexto.secundario
                                                        .copyWith(
                                                            color: AppColores
                                                                .errorTexto(
                                                                    context))
                                                    : AppTexto.metadato),
                                          ),
                                        ],
                                      ),
                                    ),
                              ],
                            ),
                      ]),
                      // F3B-28 (nivel 4): herramientas y
                      // detalle técnico, plegados al final
                      // bajo un solo pliegue — el
                      // diagnóstico técnico y exportar la
                      // bitácora dejan de competir con la
                      // lectura principal.
                      DetalleTecnicoSistema(
                        hijos: [
                          OutlinedButton.icon(
                            onPressed: () => Navigator.of(context).push(
                              RutaIron(
                                  builder: (_) =>
                                      const SeccionDiagnosticoScreen()),
                            ),
                            icon: const Icon(Icons.analytics_rounded),
                            label: const Text('Diagnóstico técnico'),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(48),
                            ),
                          ),
                          const SizedBox(height: AppEspacio.sm),
                          OutlinedButton.icon(
                            onPressed: _exportandoBitacora
                                ? null
                                : _exportarBitacora,
                            icon: const Icon(Icons.share_rounded),
                            label: const Text('Exportar bitácora'),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(48),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
    );
  }
}
