/// Pantalla «Reparar sincronización» (1.28, M1-B4).
///
/// El flujo guiado de [reparar_sync.dart] en tres pasos:
/// diagnóstico en lenguaje llano → un botón «Reparar» →
/// resumen de qué se arregló y qué queda (lo del dueño,
/// apartado y explicado; nunca se toca desde aquí).
///
/// Se entra desde el banner de error («Ver qué quedó») y
/// desde la Salud de la sincronización.
library;

import 'package:flutter/material.dart';

import '../app_log.dart';
import '../auth.dart';
import '../errores_sync.dart';
import '../reparar_sync.dart';
import '../sync.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'cola.dart';
import 'componentes.dart';
import 'diseno.dart';

class RepararSyncScreen extends StatefulWidget {
  const RepararSyncScreen({
    super.key,
    this.diagnosticoParaTest,
    this.reparacionParaTest,
  });

  /// Costuras de test (G08-1): sustituyen la foto de
  /// atascos y la reparación reales. En producción son
  /// null y corren [capturarAtascos] / [ejecutarReparacion].
  final Future<FotoAtascos> Function()? diagnosticoParaTest;
  final Future<
          ({
            FotoAtascos antes,
            FotoAtascos despues,
            int divergentesManifiesto,
            bool syncCorrio,
            String? syncError,
          })>
      Function()? reparacionParaTest;

  @override
  State<RepararSyncScreen> createState() => _RepararSyncScreenState();
}

enum _FaseReparar { diagnostico, reparando, resumen, error }

/// F3B-28: el veredicto del diagnóstico en UNA frase
/// (nivel 1 de la plantilla de sistema): cuántas cosas
/// hay por atender y cómo se reparten entre lo que se
/// repara solo y lo que decide el dueño. Sin hallazgos
/// no hay frase: el veredicto es el «Todo está en orden»
/// de siempre y no se duplica. Pura.
String? fraseVeredictoReparar({
  required int autoReparables,
  required int delDueno,
}) {
  final total = autoReparables + delDueno;
  if (total == 0) return null;
  final partes = <String>[
    if (autoReparables > 0)
      '$autoReparables se '
          '${autoReparables == 1 ? 'repara sola' : 'reparan solas'}',
    if (delDueno > 0)
      '$delDueno ${delDueno == 1 ? 'la decides' : 'las decides'} tú',
  ];
  return 'La revisión encontró $total '
      '${total == 1 ? 'cosa' : 'cosas'} por atender: '
      '${partes.join(' y ')}.';
}

class _RepararSyncScreenState extends State<RepararSyncScreen> {
  _FaseReparar _fase = _FaseReparar.diagnostico;
  bool _cargando = true;
  FotoAtascos? _foto;
  ({
    FotoAtascos antes,
    FotoAtascos despues,
    int divergentesManifiesto,
    bool syncCorrio,
    String? syncError,
  })? _resultado;
  // G08-1: el fallo de diagnóstico/reparación tiene fase
  // propia (error visible con salida y reintento); antes
  // una excepción dejaba la pantalla en «reparando» para
  // siempre: círculo sin mensaje, sin salida y sin
  // reintento.
  String? _error;
  bool _falloDiagnostico = false;
  bool _diagnosticando = false;
  // 1.39 (GD-05): la corrida que dispara «Sincronizar
  // ahora» desde el propio diagnóstico.
  bool _sincronizandoAhora = false;
  // F3B-28: la frescura del veredicto (nivel 1) — cuándo
  // se tomó la foto que la pantalla está leyendo.
  DateTime? _diagnosticadoEn;

  @override
  void initState() {
    super.initState();
    // 1.49 (A1-20·d): idem Salud — sin ser dueño no se
    // diagnostica nada que no se vaya a enseñar.
    if (AuthService().isOwner) _diagnosticar();
  }

  Future<void> _diagnosticar() async {
    // F02-z01_sync_1-3 (r2): sin guarda ni setState previo,
    // el reintento desde el error no mostraba «reintentando»
    // y un doble toque lanzaba diagnósticos solapados.
    if (_diagnosticando) return;
    _diagnosticando = true;
    if (mounted && !_cargando) {
      setState(() {
        _cargando = true;
        _fase = _FaseReparar.diagnostico;
      });
    }
    try {
      final foto =
          await (widget.diagnosticoParaTest?.call() ?? capturarAtascos());
      if (!mounted) return;
      setState(() {
        _foto = foto;
        _diagnosticadoEn = ahoraHabana();
        _cargando = false;
        _fase = _FaseReparar.diagnostico;
        _resultado = null;
        _error = null;
      });
    } catch (e) {
      AppLog.error('sync', 'reparar_diagnostico_fallo', d: '$e');
      if (!mounted) return;
      setState(() {
        _cargando = false;
        _fase = _FaseReparar.error;
        _error = mensajeErrorAmable(e);
        _falloDiagnostico = true;
      });
    } finally {
      _diagnosticando = false;
    }
  }

  /// 1.39 (GD-05): la acción que el aviso de error
  /// promete («reintenta la sincronización»): hasta esta
  /// corrección la pantalla no tenía NINGÚN botón de
  /// sincronizar y la promesa quedaba en el aire. Corre
  /// el motor y vuelve a diagnosticar con el resultado.
  Future<void> _sincronizarAhora() async {
    // P-GES-13: la misma guarda única de operación.
    if (_sincronizandoAhora ||
        _diagnosticando ||
        _fase == _FaseReparar.reparando) {
      return;
    }
    setState(() => _sincronizandoAhora = true);
    try {
      await SyncEngine.instance.run(forzar: true);
    } catch (_) {
      // El desenlace lo dice el diagnóstico siguiente
      // (error vivo o aviso persistido), no esta llamada.
    }
    if (!mounted) return;
    setState(() => _sincronizandoAhora = false);
    await _diagnosticar();
  }

  Future<void> _reparar() async {
    // P-GES-13 (1.48): UNA sola operación a la vez
    // (diagnóstico / sincronizar / reparar) con guarda
    // real: antes _reparar no miraba las demás banderas y
    // un toque durante el diagnóstico lanzaba la
    // reparación encima.
    if (_diagnosticando ||
        _sincronizandoAhora ||
        _fase == _FaseReparar.reparando) {
      return;
    }
    setState(() => _fase = _FaseReparar.reparando);
    try {
      final r =
          await (widget.reparacionParaTest?.call() ?? ejecutarReparacion());
      if (!mounted) return;
      setState(() {
        _resultado = r;
        _foto = r.despues;
        _fase = _FaseReparar.resumen;
        _error = null;
      });
    } catch (e) {
      AppLog.error('sync', 'reparar_pantalla_fallo', d: '$e');
      if (!mounted) return;
      setState(() {
        _fase = _FaseReparar.error;
        _error = mensajeErrorAmable(e);
        _falloDiagnostico = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // Yunque R4-M3-3: la reparación (comprobación completa
    // del manifiesto + sync forzada) es herramienta del
    // dueño, como la Salud — antes cualquier staff la
    // disparaba desde el banner de error, sin puerta.
    if (!AuthService().isOwner) {
      return Scaffold(
          appBar: appBarIron( 'Reparar sincronización'),
          body: const EstadoVacio(
            icono: Icons.build_rounded,
            titulo: 'Solo el dueño',
            subtitulo: 'La reparación de la sincronización '
                'comprueba y redescarga el espejo interno: '
                'solo la ve el dueño.',
          ));
    }
    return Scaffold(
      appBar: appBarIron( 'Reparar sincronización'),
      body: _cargando
          ? const EstadoCargando(texto: 'Revisando la sincronización…')
          : ListView(
              padding: const EdgeInsets.all(AppEspacio.lg),
              children: switch (_fase) {
                _FaseReparar.diagnostico => _vistaDiagnostico(),
                _FaseReparar.reparando => _vistaReparando(),
                _FaseReparar.resumen => _vistaResumen(),
                _FaseReparar.error => _vistaError(),
              },
            ),
    );
  }

  Widget _tarjetaHallazgos(
      String titulo, IconData icono, List<HallazgoReparacion> hs,
      {bool esDueno = false}) {
    if (hs.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.md),
      child: Tarjeta(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icono,
                    size: 20,
                    color: esDueno ? AppColores.alerta : AppColores.naranja),
                const SizedBox(width: AppEspacio.sm),
                Expanded(child: Text(titulo, style: AppTexto.subtitulo)),
              ],
            ),
            const SizedBox(height: AppEspacio.sm),
            for (final h in hs) ...[
              Text(h.titulo, style: AppTexto.cuerpo),
              const SizedBox(height: 2),
              Text(h.detalle, style: AppTexto.secundario),
              const SizedBox(height: AppEspacio.sm),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _vistaDiagnostico() {
    final foto = _foto!;
    final hallazgos = clasificarHallazgos(foto);
    final auto = hallazgos.where((h) => h.clase == ClaseHallazgo.auto).toList();
    final dueno =
        hallazgos.where((h) => h.clase == ClaseHallazgo.dueno).toList();
    // ARGON-RESTO-A (A3): el error vigente del motor se
    // enseña AQUÍ, primero. Hasta la 1.37.1 el banner
    // desplegaba su mensaje y su «Qué hacer:»; G10 lo
    // delegó a esta pantalla («el texto completo del
    // error y su guía viven allí») pero la foto de
    // atascos no lo trae: con la cola vacía y la bajada
    // fallida, el diagnóstico decía «todo está en orden»
    // y la guía se perdía. Los textos son los del pie
    // retirado, palabra por palabra.
    final errSync = SyncEngine.instance.currentStatus.lastError;
    // El error VIVO dura poco: cada emisión ligera del
    // motor lo sustituye y el fallo queda como aviso
    // PERSISTIDO (avisoSyncCorto). El diagnóstico habla
    // de los dos estados: si solo mirara el vivo, la
    // mitad de las visitas a esta pantalla tras un
    // fallo volverían a no decir ni la causa.
    final avisoPersistido = errSync == null
        ? SyncEngine.instance.currentStatus.avisoSyncCorto
        : null;
    // F3B-28 (nivel 1): frescura y veredicto en una
    // frase abren la vista — el detalle (error vivo,
    // hallazgos por clase) va debajo, como siempre.
    // 1.50 (A1-16·d): el titular cuenta OPERACIONES (los totales
    // de la foto, los mismos del resumen y la bitácora), no el nº
    // de categorías de hallazgo — que además infla un aviso
    // informativo (teléfono compartido) como si fuera un atasco.
    final fraseVeredicto = fraseVeredictoReparar(
        autoReparables: foto.reparablesAuto, delDueno: foto.deDueno);
    return [
      if (_diagnosticadoEn != null) ...[
        Text(
          'Revisión de las '
          '${_diagnosticadoEn!.hour.toString().padLeft(2, '0')}:'
          '${_diagnosticadoEn!.minute.toString().padLeft(2, '0')}'
          ' — lo de abajo lee de esta revisión.',
          style: AppTexto.minuscula
              .copyWith(color: AppColores.textoSecundario(context)),
        ),
        const SizedBox(height: AppEspacio.sm),
      ],
      if (fraseVeredicto != null) ...[
        AvisoEstado(tipo: TipoAviso.aviso, texto: fraseVeredicto),
        const SizedBox(height: AppEspacio.md),
      ],
      if (errSync != null) ...[
        AvisoEstado(
          tipo: TipoAviso.error,
          texto: 'No se pudo sincronizar: ${errSync.mensaje}',
        ),
        if (errSync.accionTexto.isNotEmpty) ...[
          const SizedBox(height: AppEspacio.sm),
          Text('Qué hacer: ${errSync.accionTexto}', style: AppTexto.cuerpo),
        ],
        if (errSync.datosGuardadosLocalmente) ...[
          const SizedBox(height: AppEspacio.xs),
          const Text(
            'Tus cambios están guardados en este teléfono.',
            style: AppTexto.secundario,
          ),
        ],
        const SizedBox(height: AppEspacio.md),
      ],
      if (avisoPersistido != null) ...[
        AvisoEstado(
          tipo: TipoAviso.error,
          texto: 'No se pudo sincronizar: $avisoPersistido',
        ),
        const SizedBox(height: AppEspacio.sm),
        const Text(
          'Qué hacer: reintenta la sincronización; si el '
          'fallo sigue, ejecuta la reparación desde esta '
          'pantalla. Tus cambios están guardados en este '
          'teléfono.',
          style: AppTexto.cuerpo,
        ),
        const SizedBox(height: AppEspacio.md),
      ],
      // 1.39 (GD-05): las acciones que el aviso promete,
      // AQUÍ: sincronizar ahora y —cuando la foto no trae
      // nada auto-reparable y el botón «Reparar» normal
      // no sale— comprobar y reparar igual. Sin esto, la
      // pantalla prometía dos acciones que no ofrecía.
      if (errSync != null || avisoPersistido != null) ...[
        // F2E-20: una sola acción primaria por vista — si
        // hay hallazgos auto-reparables, la primaria es
        // «Reparar» y «Sincronizar ahora» baja a secundaria.
        if (auto.isNotEmpty)
          OutlinedButton.icon(
            onPressed: _sincronizandoAhora ? null : _sincronizarAhora,
            icon: const Icon(Icons.sync_rounded),
            label: Text(_sincronizandoAhora
                ? 'Sincronizando…'
                : 'Sincronizar ahora'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
          )
        else
          FilledButton.icon(
            onPressed: _sincronizandoAhora ? null : _sincronizarAhora,
            icon: const Icon(Icons.sync_rounded),
            label: Text(_sincronizandoAhora
                ? 'Sincronizando…'
                : 'Sincronizar ahora'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
          ),
        if (auto.isEmpty) ...[
          const SizedBox(height: AppEspacio.sm),
          OutlinedButton.icon(
            onPressed: _reparar,
            icon: const Icon(Icons.build_rounded),
            label: const Text('Comprobar y reparar igual'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
          ),
        ],
        const SizedBox(height: AppEspacio.md),
      ],
      const Text(
        'Esto es lo que la revisión encontró en este teléfono:',
        style: AppTexto.secundario,
      ),
      const SizedBox(height: AppEspacio.md),
      if (!foto.fotoCompleta)
        // Yunque R4-M3-1: con lecturas fallidas la foto es
        // parcial — jamás el verde de «todo en orden» sobre
        // ceros que pueden ser errores de lectura.
        AvisoEstado(
          tipo: TipoAviso.error,
          texto: 'La revisión no se pudo completar: '
              '${foto.lecturasFallidas} '
              '${foto.lecturasFallidas == 1 ? 'lectura falló' : 'lecturas fallaron'} '
              'al revisar este teléfono. Lo que se ve abajo '
              'puede estar incompleto; vuelve a revisar y, '
              'si sigue fallando, exporta la bitácora desde '
              'la Salud de la sincronización.',
        ),
      if (!foto.fotoCompleta) ...[
        const SizedBox(height: AppEspacio.sm),
        // (1.36 H-B4 136-901) el botón que el texto promete.
        OutlinedButton.icon(
          onPressed: _diagnosticar,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Volver a revisar'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
          ),
        ),
      ],
      if (hallazgos.isEmpty &&
          foto.fotoCompleta &&
          errSync == null &&
          avisoPersistido == null)
        // 1.29 (Oleada 6, D-16): el «todo está bien» de
        // reparar sync también habla el lenguaje de
        // estados de la casa (AvisoEstado), como la Salud.
        // 1.39 (GD-05): el verde ya NO convive con un
        // error de sync vivo o persistido: antes la
        // pantalla pintaba el aviso rojo y acto seguido
        // «Todo está en orden», contradiciéndose en dos
        // colores a la vez.
        const AvisoEstado(
          tipo: TipoAviso.exito,
          texto: 'Todo está en orden: no hay nada atascado.',
        ),
      if (hallazgos.isEmpty &&
          (errSync != null || avisoPersistido != null || !foto.fotoCompleta))
        // F2E-20: la intro no promete un contenido que no
        // llega: sin hallazgos, la vista cierra con su
        // estado (el fallo es de la sincronización, arriba).
        const AvisoEstado(
          tipo: TipoAviso.aviso,
          texto: 'La revisión no encontró nada que reparar '
              'en este teléfono: el problema está en la '
              'sincronización (el aviso de arriba).',
        ),
      _tarjetaHallazgos('Se repara solo', Icons.build_circle_rounded, auto),
      _tarjetaHallazgos('Lo decide el dueño', Icons.person_rounded, dueno,
          esDueno: true),
      if (auto.isNotEmpty) ...[
        const SizedBox(height: AppEspacio.sm),
        FilledButton.icon(
          onPressed: _reparar,
          icon: const Icon(Icons.build_rounded),
          label: const Text('Reparar'),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
          ),
        ),
        const SizedBox(height: AppEspacio.sm),
        const Text(
          'Reparar comprueba todas las tablas contra el '
          'servidor, vuelve a descargar las desfasadas y '
          'reintenta lo que falló. No borra nada tuyo.',
          style: AppTexto.secundario,
        ),
      ],
      if (dueno.isNotEmpty) ...[
        const SizedBox(height: AppEspacio.sm),
        OutlinedButton.icon(
          onPressed: () => Navigator.of(context).push(
            RutaIron(builder: (_) => const ColaScreen()),
          ),
          icon: const Icon(Icons.list_alt_rounded),
          label: const Text('Ver la cola'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
          ),
        ),
      ],
    ];
  }

  /// G08-1: el fallo se ve, se puede reintentar y se puede
  /// salir — el giro de «reparando» solo vive mientras la
  /// reparación vive.
  List<Widget> _vistaError() {
    return [
      EstadoError(
        titulo: _falloDiagnostico
            ? 'No se pudo revisar la sincronización'
            : 'La reparación no se pudo completar',
        detalle: _error,
        onReintentar: _falloDiagnostico ? _diagnosticar : _reparar,
      ),
      Center(
        child: TextButton.icon(
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.arrow_back_rounded),
          label: const Text('Volver'),
          style: TextButton.styleFrom(
              minimumSize: const Size(0, 48)),
        ),
      ),
    ];
  }

  List<Widget> _vistaReparando() {
    return const [
      SizedBox(height: 48),
      Center(child: CircularProgressIndicator()),
      SizedBox(height: AppEspacio.lg),
      Center(
        child: Text(
          'Comprobando tablas y sincronizando…\n'
          'Puede tardar un poco si hay tablas que re-descargar.',
          textAlign: TextAlign.center,
          style: AppTexto.secundario,
        ),
      ),
    ];
  }

  List<Widget> _vistaResumen() {
    final r = _resultado!;
    final quedan = clasificarHallazgos(r.despues);
    final quedanAuto =
        quedan.where((h) => h.clase == ClaseHallazgo.auto).toList();
    final quedanDueno =
        quedan.where((h) => h.clase == ClaseHallazgo.dueno).toList();
    final arregladoAuto = r.antes.reparablesAuto - r.despues.reparablesAuto;
    // 1.38 (DES-BU-05): con todo en orden, el veredicto lo
    // dice UNA sola vez el AvisoEstado de éxito de abajo:
    // la línea «no encontró tablas desfasadas» y la de
    // «no quedó nada pendiente de despejar» sobran en la
    // tarjeta (eran el mismo «todo bien» tres veces). La
    // línea de divergentes se queda cuando encontró alguna
    // (>0) o la comprobación no corrió (<0), y la de
    // despeje cuando despejó algo o no se pudo leer.
    // P-GES-13 (1.48, B08-P21/B13-P3): «Todo quedó en
    // orden» exige TAMBIÉN que la sincronización de la
    // reparación haya corrido y sin error: con la sync
    // caída, la foto local limpia no basta para el verde.
    final syncEnOrden =
        r.syncCorrio && (r.syncError == null || r.syncError!.isEmpty);
    final todoEnOrden = quedanAuto.isEmpty &&
        quedanDueno.isEmpty &&
        r.despues.fotoCompleta &&
        syncEnOrden;
    final mostrarDespeje = !(r.antes.fotoCompleta && r.despues.fotoCompleta) ||
        arregladoAuto > 0 ||
        !todoEnOrden;
    final hayCuerpoResumen = r.divergentesManifiesto != 0 || mostrarDespeje;
    return [
      // DES-BU-05: sin cuerpo que decir (todo en orden y
      // nada encontrado ni despejado), la tarjeta de
      // Resumen no sale: manda el AvisoEstado de éxito.
      if (hayCuerpoResumen) ...[
        Tarjeta(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                      r.despues.reparablesAuto == 0 && r.despues.deDueno == 0
                          ? Icons.check_circle_rounded
                          : Icons.info_rounded,
                      color: r.despues.reparablesAuto == 0 &&
                              r.despues.deDueno == 0
                          ? AppColores.exito
                          : AppColores.alerta),
                  const SizedBox(width: AppEspacio.sm),
                  const Expanded(
                      child: Text('Resumen', style: AppTexto.subtitulo)),
                ],
              ),
              const SizedBox(height: AppEspacio.sm),
              if (r.divergentesManifiesto > 0)
                Text(
                  // (1.36 H-B4 136-901/903) «se mandaron a
                  // re-descargar» solo si la corrida corrió.
                  r.syncCorrio
                      ? 'La comprobación encontró ${r.divergentesManifiesto} '
                          '${r.divergentesManifiesto == 1 ? 'tabla desfasada' : 'tablas desfasadas'} '
                          'y se mandaron a re-descargar.'
                      : 'La comprobación encontró ${r.divergentesManifiesto} '
                          '${r.divergentesManifiesto == 1 ? 'tabla desfasada' : 'tablas desfasadas'}, '
                          'pero la sincronización no corrió: aún no se '
                          'han re-descargado. Vuelve a revisar.',
                  style: AppTexto.cuerpo,
                ),
              if (r.divergentesManifiesto == 0 && !todoEnOrden)
                const Text(
                  'La comprobación no encontró tablas desfasadas.',
                  style: AppTexto.cuerpo,
                ),
              if (r.divergentesManifiesto < 0)
                Text(
                  r.syncCorrio
                      ? 'La comprobación no pudo completarse (¿sin '
                          'conexión?). La sincronización se ejecutó igual.'
                      : 'La comprobación no pudo completarse (¿sin '
                          'conexión?) y la sincronización tampoco '
                          'corrió. Vuelve a revisar.',
                  style: AppTexto.cuerpo,
                ),
              if (mostrarDespeje) const SizedBox(height: AppEspacio.xs),
              // Yunque R4-M3-1: el «se despejaron N» solo es
              // verdad con AMBAS fotos completas; con fallos
              // de lectura la diferencia puede ser un cero
              // fabricado por el error, no una cura.
              if (mostrarDespeje)
                Text(
                  !(r.antes.fotoCompleta && r.despues.fotoCompleta)
                      ? 'La revisión de antes o de después no se '
                          'pudo leer completa: no se puede asegurar '
                          'cuánto se despejó. Vuelve a revisar.'
                      : arregladoAuto > 0
                          ? 'Se despejaron $arregladoAuto '
                              '${arregladoAuto == 1 ? 'cosa atascada' : 'cosas atascadas'}.'
                          : 'No quedó nada pendiente de despejar por la '
                              'reparación.',
                  style: AppTexto.cuerpo,
                ),
            ],
          ),
        ),
        const SizedBox(height: AppEspacio.md),
      ],
      if (!r.despues.fotoCompleta)
        // Yunque R4-M3-1: sin foto completa no hay «todo
        // quedó en orden» que valga.
        const AvisoEstado(
          tipo: TipoAviso.error,
          texto: 'La revisión final no se pudo completar: '
              'puede quedar algo atascado sin verse. Vuelve '
              'a revisar.',
        ),
      if (quedanAuto.isEmpty &&
          quedanDueno.isEmpty &&
          r.despues.fotoCompleta &&
          !syncEnOrden)
        // P-GES-13: la foto local quedó limpia pero la
        // sincronización no corrió o terminó con error:
        // se dice, con el error nombrado, no el verde.
        AvisoEstado(
          tipo: TipoAviso.error,
          texto: !r.syncCorrio
              ? 'La reparación limpió este teléfono, pero la '
                  'sincronización no corrió: lo reparado aún '
                  'no llegó al servidor. Vuelve a revisar.'
              : 'La reparación limpió este teléfono, pero la '
                  'sincronización terminó con error: '
                  '${r.syncError}. Vuelve a revisar.',
        ),
      if (quedanAuto.isEmpty &&
          quedanDueno.isEmpty &&
          r.despues.fotoCompleta &&
          syncEnOrden)
        // D-16: «todo quedó en orden» como AvisoEstado.
        const AvisoEstado(
          tipo: TipoAviso.exito,
          texto: 'Todo quedó en orden.',
        ),
      if ((quedanAuto.isNotEmpty || quedanDueno.isNotEmpty) &&
          r.despues.fotoCompleta)
        // D-16: «quedan cambios» como AvisoEstado. (Con la
        // foto parcial manda el aviso de error de arriba:
        // un «no queda nada listado» no debe leerse como
        // «queda esto y solo esto».)
        const AvisoEstado(
          tipo: TipoAviso.aviso,
          texto: 'Todavía quedan cosas por revisar: están '
              'listadas justo abajo.',
        ),
      _tarjetaHallazgos('Todavía queda (se repara solo)',
          Icons.build_circle_rounded, quedanAuto),
      _tarjetaHallazgos(
          'Queda para el dueño', Icons.person_rounded, quedanDueno,
          esDueno: true),
      if (quedanDueno.isNotEmpty)
        OutlinedButton.icon(
          onPressed: () => Navigator.of(context).push(
            RutaIron(builder: (_) => const ColaScreen()),
          ),
          icon: const Icon(Icons.list_alt_rounded),
          label: const Text('Ver la cola'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
          ),
        ),
      const SizedBox(height: AppEspacio.sm),
      TextButton.icon(
        onPressed: _diagnosticar,
        icon: const Icon(Icons.refresh_rounded),
        label: const Text('Volver a revisar'),
      ),
    ];
  }
}
