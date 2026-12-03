// lib/ui/actualizar_app_screen.dart (Gestion)
// PORTE 1.43 · P4: la habitación única de la
// actualización de Gestión — espejo de la de Clientes
// adaptado al registro staff: enseña el estado real de
// la release ofrecida y deja hacer el flujo entero sin
// salir de la app (descargar con pausa y reanudación,
// preparar la ligera, comprobar e instalar).
//
// Adaptaciones de Gestión (espec):
// - SIN guarda de entreno (adaptación 3): no hay sesión
//   larga equivalente; instalar es acción explícita
//   del staff y `instalar()` no difiere por sonda.
// - SIN WhatsApp ni Firebase en texto alguno
//   (rectificación de Jc, 2026-12-03: Firebase queda
//   FUERA de la distribución de Gestión): el respaldo
//   es el ZIP de siempre, y así se dice.
// - SIN notas de la release (adaptación 8): la oferta
//   de Gestión no trae `notes`.
//
// Nada aquí bloquea la app: la pantalla se puede
// abandonar en cualquier momento; la actualización se
// ofrece, no se impone.
import 'dart:async';

import 'package:flutter/material.dart';

import '../actualizacion_app.dart';
import '../actualizacion_textos.dart';
import '../actualizador_controlador.dart';
import '../actualizador_estado.dart';
import '../actualizador_fuente.dart';
import '../actualizador_telemetria.dart';
import '../version_aviso.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';

/// La sesión de actualización vigente según el gestor
/// ÚNICO por proceso (N-02): descubre la oferta por la
/// fuente staff (RPC del manifiesto) y se la entrega al
/// contenedor del gestor, que es quien la renueva. Es
/// el enganche que comparten las puertas (home tras el
/// pull, Ajustes al abrir, esta pantalla al abrir sin
/// oferta conocida): ninguna puerta fabrica su propio
/// controlador ni su propio ciclo de refresco.
Future<({ActualizadorControlador controlador, OfertaActualizacion? oferta})>
    sesionActualizacionVigente() async {
  final oferta = await FuenteActualizacionRemota().ofertaVigente();
  final controlador =
      await GestorSesionActualizacion.instancia.obtener(oferta: oferta);
  return (controlador: controlador, oferta: oferta);
}

/// Abre la habitación única con EL controlador de la
/// sesión (N-02): el gestor crea UNA instancia por
/// proceso y la comparte con la banda, la ventana y
/// Ajustes — la pantalla ya no fabrica un controlador
/// efímero que pisaba el estado de la descarga en
/// curso. Si el llamador ya conoce la oferta (la banda
/// de home), la pasa; si no, se descubre por la fuente
/// staff antes de abrir.
Future<void> abrirActualizarApp(
  BuildContext context, {
  OfertaActualizacion? oferta,
  VeredictoVersionGestion? veredicto,
}) async {
  final ActualizadorControlador controlador;
  if (oferta != null) {
    controlador =
        await GestorSesionActualizacion.instancia.obtener(oferta: oferta);
  } else {
    controlador = (await sesionActualizacionVigente()).controlador;
  }
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ActualizarAppScreen(
        controlador: controlador,
        veredicto: veredicto,
      ),
    ),
  );
}

class ActualizarAppScreen extends StatefulWidget {
  final ActualizadorControlador controlador;
  final VeredictoVersionGestion? veredicto;

  const ActualizarAppScreen({
    super.key,
    required this.controlador,
    this.veredicto,
  });

  @override
  State<ActualizarAppScreen> createState() => _ActualizarAppScreenState();
}

class _ActualizarAppScreenState extends State<ActualizarAppScreen> {
  EstadoDescarga? _estado;
  bool _cargando = true;
  bool _trabajando = false;

  /// Yunque 1.43 (A-08): «Cancelar» tocado con la red
  /// muda — la cancelación se honra entre bloques o al
  /// saltar el timeout de inactividad (hasta 45 s); sin
  /// esta bandera la pantalla seguía diciendo
  /// «Descargando…» sin respuesta visible al toque.
  bool _cancelando = false;
  bool _wifiOnly = true;
  Timer? _sondeo;

  /// DELTA (N-13): la vía ligera según el predicado
  /// único, evaluado contra disco y puente al abrir (y
  /// reevaluado si la oferta cambia). Null = aún no
  /// evaluado: la pantalla pinta la vía completa hasta
  /// saberlo — nunca promete el tamaño ligero sin
  /// comprobar.
  bool? _ligera;
  String? _ligeraDeRelease;

  ActualizadorControlador get _c => widget.controlador;
  OfertaActualizacion? get _oferta => _c.oferta;

  @override
  void initState() {
    super.initState();
    unawaited(_refrescar());
  }

  void _evaluarLigera() {
    final oferta = _oferta;
    if (oferta == null || oferta.parche == null) {
      _ligera = false;
      return;
    }
    if (_ligeraDeRelease == oferta.releaseId && _ligera != null) return;
    _ligeraDeRelease = oferta.releaseId;
    esLigeraDisponibleAhora(oferta).then((v) {
      if (mounted) setState(() => _ligera = v);
    }).catchError((_) {
      if (mounted) setState(() => _ligera = false);
    });
  }

  @override
  void dispose() {
    _sondeo?.cancel();
    super.dispose();
  }

  Future<void> _refrescar() async {
    final estado = await _c.refrescar();
    if (!mounted) return;
    setState(() {
      _estado = estado;
      _cargando = false;
      if (estado != null) _wifiOnly = estado.wifiOnly;
    });
    _evaluarLigera();
  }

  Future<void> _descargar({bool forzarCompleta = false}) async {
    setState(() => _trabajando = true);
    _sondeo?.cancel();
    _sondeo = Timer.periodic(const Duration(milliseconds: 700),
        (_) => unawaited(_refrescarSuave()));
    try {
      final estado = await _c.descargarOReanudar(
          wifiOnly: _wifiOnly, forzarCompleta: forzarCompleta);
      if (!mounted) return;
      setState(() => _estado = estado);
    } finally {
      _sondeo?.cancel();
      if (mounted) {
        setState(() {
          _trabajando = false;
          _cancelando = false;
        });
      }
    }
    _evaluarLigera();
  }

  /// DELTA: la preparación del parche (fase parcheListo
  /// → aplicando → lista). El progreso real llega del
  /// puente por el getter del controlador; el sondeo lo
  /// repinta.
  Future<void> _aplicar() async {
    setState(() => _trabajando = true);
    _sondeo?.cancel();
    _sondeo = Timer.periodic(const Duration(milliseconds: 700),
        (_) => unawaited(_refrescarSuave()));
    try {
      final estado = await _c.aplicarParche();
      if (!mounted) return;
      setState(() => _estado = estado);
    } finally {
      _sondeo?.cancel();
      if (mounted) setState(() => _trabajando = false);
    }
    _evaluarLigera();
  }

  Future<void> _refrescarSuave() async {
    // SOLO lectura: refrescar() reconcilia (recorta el
    // parcial a lo persistido) y corrompería la pasada
    // en curso; el sondeo durante la descarga lee el
    // estado que el propio descargador va persistiendo.
    final estado = await _c.estadoPersistido();
    if (!mounted || estado == null) return;
    setState(() => _estado = estado);
  }

  Future<void> _instalar() async {
    final r = await _c.instalar();
    if (!mounted) return;
    switch (r) {
      case ResultadoInstalacion.instaladorAbierto:
        _snack('Sigue los pasos del instalador para terminar.');
      case ResultadoInstalacion.sinPermiso:
        await showDialog<void>(
          context: context,
          builder: (ctx) => DialogoApp(
            titulo: 'Falta un permiso',
            iconoTitulo: Icons.install_mobile_rounded,
            contenido: const Text(
                'Android pide que permitas a esta app instalar '
                'su propia actualización. Te llevamos al ajuste: '
                'actívalo y vuelve para tocar «Instalar».'),
            acciones: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Luego'),
              ),
              TextButton(
                onPressed: () {
                  Navigator.of(ctx).pop();
                  unawaited(_c.abrirAjustesInstalacion());
                },
                child: const Text('Ir al ajuste'),
              ),
            ],
          ),
        );
      case ResultadoInstalacion.revocada:
        _snack('Esta actualización se retiró: ya no se instala.');
        unawaited(_refrescar());
      case ResultadoInstalacion.noLista:
        _snack('Primero descarga la actualización.');
      case ResultadoInstalacion.error:
        _snack('No se pudo abrir el instalador. Inténtalo de nuevo.');
    }
  }

  void _snack(String texto) => mostrarSnack(context, texto);

  String _textoError(String? error) {
    // DELTA (corrección N-14, que aquí nace corregida):
    // el error llega a veces como código pelado y a
    // veces como «código: detalle» (el detalle técnico
    // del descargador, p. ej. «sin_espacio: solo quedan
    // X MB») — se normaliza a la CLAVE antes de mapear,
    // y el mapa cubre las dos grafías históricas de sin
    // espacio, la renovación y los motivos delta: un
    // código sin mapear ya no cae en el genérico de
    // conexión mintiendo sobre la causa.
    final clave = (error ?? '').split(':').first.trim();
    switch (clave) {
      case 'sin_espacio':
      case 'sinEspacio':
        return 'No hay espacio suficiente en el teléfono. '
            'Libera algo de espacio y vuelve a intentarlo.';
      case 'verificacion_hash':
      case 'verificacion_tamano':
      case 'verificacion_paquete':
      case 'verificacion_version':
      case 'verificacion_certificado':
      case 'verificacion_ilegible':
      case 'verificacion_sha':
      case 'sha':
        return 'El archivo que llegó no coincide con lo que se '
            'publicó, así que NO se instala. Puedes '
            'intentarlo de nuevo.';
      case 'urlCaducada':
        return 'El enlace de descarga caducó. Toca «Reintentar» '
            'para pedir uno nuevo.';
      case 'renovacionFallida':
        return 'No se pudo pedir un enlace nuevo al servidor. '
            'Revisa la conexión y toca «Reintentar».';
      case MarcaCaida.wifi:
        return 'La actualización ligera no funcionó en este '
            'teléfono; se baja la versión completa.';
      case MarcaCaida.datos:
        return 'La actualización ligera no funcionó en este '
            'teléfono.';
      default:
        // Los motivos delta (MotivoDelta.*) y cualquier
        // código propio de la vía ligera caen aquí con
        // su texto: la ligera se descartó y la completa
        // es el camino.
        if (clave.startsWith('delta_') ||
            clave == MotivoDelta.shaParche ||
            clave == MotivoDelta.shaOrigen ||
            clave == MotivoDelta.noLegible ||
            clave == MotivoDelta.splits ||
            clave == MotivoDelta.errorAplicador ||
            clave == MotivoDelta.verificacionReconstruido ||
            clave == MotivoDelta.interrumpida2x) {
          return 'La actualización ligera no se pudo usar en '
              'este teléfono. Puedes bajar la versión completa.';
        }
        return 'La descarga se cortó. Revisa la conexión y '
            'toca «Reintentar»: sigue desde donde iba.';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: appBarIron(context, 'Actualización de la app'),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(AppEspacio.lg),
          children: [
            if (_cargando)
              const Padding(
                padding: EdgeInsets.only(top: AppEspacio.xxl),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_oferta == null)
              _sinOferta()
            else
              _conOferta(),
          ],
        ),
      ),
    );
  }

  Widget _sinOferta() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'No hay ninguna actualización ofrecida ahora mismo. '
          'Cuando se publique una versión nueva de Gestión, '
          'aparecerá aquí y en la pantalla principal.',
          style: AppTexto.cuerpo
              .copyWith(color: AppColores.textoSecundario(context)),
        ),
        const SizedBox(height: AppEspacio.lg),
        _notaRespaldoZip(),
      ],
    );
  }

  Widget _conOferta() {
    final oferta = _oferta!;
    final estado = _estado;
    final fase = estado?.fase ?? FaseDescarga.ofrecida;
    final descargados = estado?.downloadedBytes ?? 0;
    final total = oferta.tamanoBytes;
    final hijos = <Widget>[
      Text(
        'Versión ${oferta.version ?? oferta.versionCode} disponible',
        style: AppTexto.subtitulo
            .copyWith(color: AppColores.texto(context)),
      ),
      const SizedBox(height: AppEspacio.sm),
      // DELTA (§3): con la vía ligera disponible, el
      // tamaño que manda es el del parche y el ahorro va
      // en la misma línea; sin ella, el texto de siempre.
      if (_ligera == true && oferta.parche != null)
        Text(
          'Actualización ligera: ${mbActualizacion(oferta.parche!.tamanoBytes)} MB '
          '(la completa serían ${mbActualizacion(total)} MB; te ahorras '
          '${mbActualizacion(total - oferta.parche!.tamanoBytes)} MB). Solo se '
          'descarga el cambio y se prepara dentro del teléfono.',
          style: AppTexto.cuerpo
              .copyWith(color: AppColores.textoSecundario(context)),
        )
      else
        Text(
          'Tamaño: ${mbActualizacion(total)} MB. La descarga se guarda en el '
          'teléfono: si se corta, sigue desde donde iba.',
          style: AppTexto.cuerpo
              .copyWith(color: AppColores.textoSecundario(context)),
        ),
      const SizedBox(height: AppEspacio.lg),
    ];

    // P3 (corrección del actualizador): mientras se
    // trabaja y la fase aún no tiene pintura propia,
    // la etapa va EN PALABRAS junto a un indicador —
    // ningún botón apagado sin texto de estado al
    // lado. `ofrecida`/`pausada` trabajando = se está
    // pidiendo el enlace (oferta, renovación, decisión
    // de vía); `parcheListo` trabajando = se está
    // comprobando el parche antes de preparar.
    if (_trabajando &&
        (fase == FaseDescarga.ofrecida ||
            fase == FaseDescarga.pausada ||
            fase == FaseDescarga.parcheListo)) {
      hijos.addAll([
        Row(children: [
          const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: AppEspacio.sm),
          Expanded(
            child: Text(
              fase == FaseDescarga.parcheListo
                  ? 'Comprobando la actualización ligera…'
                  : 'Pidiendo el enlace…',
              style: AppTexto.cuerpo
                  .copyWith(color: AppColores.textoSecundario(context)),
            ),
          ),
        ]),
        const SizedBox(height: AppEspacio.md),
      ]);
    }

    switch (fase) {
      case FaseDescarga.ofrecida:
      case FaseDescarga.pausada:
        // DELTA: la caída en datos móviles pregunta con
        // el tamaño REAL antes de bajar la completa
        // (decisión de Jc): dos botones con la respuesta,
        // nada arranca solo.
        if (estado?.ultimoError == MarcaCaida.datos) {
          hijos.addAll([
            Text(
              'La actualización ligera no funcionó en este '
              'teléfono. La versión completa es de '
              '${mbActualizacion(total)} MB. ¿Descargarla ahora con '
              'tus datos?',
              style: AppTexto.cuerpo
                  .copyWith(color: AppColores.texto(context)),
            ),
            const SizedBox(height: AppEspacio.md),
            FilledButton.icon(
              onPressed: _trabajando
                  ? null
                  : () {
                      // «Ahora con tus datos»: la pasada
                      // va SIN la guarda de solo-Wi-Fi,
                      // aunque el interruptor la tuviera.
                      setState(() => _wifiOnly = false);
                      unawaited(_descargar(forzarCompleta: true));
                    },
              icon: const Icon(Icons.download_rounded),
              label: const Text('Descargar ahora'),
            ),
            const SizedBox(height: AppEspacio.sm),
            OutlinedButton(
              onPressed: _trabajando
                  ? null
                  : () {
                      setState(() => _wifiOnly = true);
                      unawaited(_descargar(forzarCompleta: true));
                    },
              child: const Text('Esperar al Wi-Fi'),
            ),
          ]);
          break;
        }
        hijos.addAll([
          if (fase == FaseDescarga.pausada)
            Text('Descarga en pausa: ${mbActualizacion(descargados)} de '
                '${mbActualizacion(total)} MB.'),
          if (estado?.ultimoError == MarcaCaida.wifi)
            Padding(
              padding: const EdgeInsets.only(bottom: AppEspacio.sm),
              child: Text(
                'La actualización ligera no funcionó en este '
                'teléfono; se baja la versión completa.',
                style: AppTexto.cuerpo.copyWith(
                    color: AppColores.textoSecundario(context)),
              ),
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Descargar solo con Wi-Fi'),
            value: _wifiOnly,
            onChanged: _trabajando
                ? null
                : (v) => setState(() => _wifiOnly = v),
          ),
          const SizedBox(height: AppEspacio.md),
          // DELTA (§3): UN botón primario — el ligero con
          // su tamaño cuando la vía está disponible, con
          // el subtítulo del respaldo — y la completa
          // como secundaria discreta debajo.
          if (_ligera == true && oferta.parche != null) ...[
            FilledButton.icon(
              onPressed: _trabajando ? null : () => _descargar(),
              icon: const Icon(Icons.download_rounded),
              label: Text('Descargar actualización ligera '
                  '(${mbActualizacion(oferta.parche!.tamanoBytes)} MB)'),
            ),
            const SizedBox(height: AppEspacio.xs),
            Text(
              'Si la ligera no sirve en este teléfono, la app '
              'baja la completa sola con Wi-Fi y pregunta antes '
              'con datos.',
              style: AppTexto.metadato
                  .copyWith(color: AppColores.textoSecundario(context)),
            ),
            const SizedBox(height: AppEspacio.sm),
            TextButton(
              onPressed: _trabajando
                  ? null
                  : () => _descargar(forzarCompleta: true),
              child: Text(
                  'Descargar la completa (${mbActualizacion(total)} MB)'),
            ),
          ] else
            FilledButton.icon(
              onPressed: _trabajando ? null : () => _descargar(),
              icon: const Icon(Icons.download_rounded),
              label: Text(fase == FaseDescarga.pausada
                  ? 'Seguir descargando'
                  : 'Descargar actualización'),
            ),
        ]);
      case FaseDescarga.descargando:
        final esParche = estado?.via == ViaDescarga.parche;
        final bajados = esParche
            ? (estado?.parcheDownloadedBytes ?? 0)
            : descargados;
        final totalVia = esParche
            ? (estado?.parcheSizeBytes ?? oferta.parche?.tamanoBytes ?? 0)
            : total;
        hijos.addAll([
          // P3: la etapa en palabras en AMBAS vías (la
          // completa tampoco quedaba muda de texto).
          // A-08: con la cancelación pedida, la etapa lo
          // dice («Cancelando…») aunque el motor tarde
          // en honrarla con la red muda.
          Padding(
            padding: const EdgeInsets.only(bottom: AppEspacio.sm),
            child: Text(
                _cancelando
                    ? 'Cancelando…'
                    : esParche
                        ? 'Descargando la actualización ligera…'
                        : 'Descargando la actualización…',
                style: AppTexto.cuerpo.copyWith(
                    color: AppColores.textoSecundario(context))),
          ),
          LinearProgressIndicator(
              value: totalVia > 0 ? bajados / totalVia : null),
          const SizedBox(height: AppEspacio.sm),
          Text('${mbActualizacion(bajados)} de '
              '${mbActualizacion(totalVia)} MB'),
          const SizedBox(height: AppEspacio.md),
          OutlinedButton.icon(
            onPressed: () => _c.pausar(),
            icon: const Icon(Icons.pause_rounded),
            label: const Text('Pausar'),
          ),
          const SizedBox(height: AppEspacio.sm),
          // P5: Cancelar operativo también durante la
          // descarga del parche (con P2 la fase
          // `descargando` ya es alcanzable en esa vía):
          // corta la pasada y vuelve a la oferta con el
          // parcial a salvo.
          OutlinedButton.icon(
            onPressed: _cancelando
                ? null
                : () {
                    setState(() => _cancelando = true);
                    _c.cancelarDescarga();
                  },
            icon: const Icon(Icons.close_rounded),
            label: const Text('Cancelar'),
          ),
        ]);
      case FaseDescarga.parcheListo:
        hijos.addAll([
          Text(
            'La actualización ligera ya está en el teléfono. '
            'Ahora se prepara la versión nueva aquí dentro: '
            'no consume datos.',
            style: AppTexto.cuerpo
                .copyWith(color: AppColores.textoSecundario(context)),
          ),
          const SizedBox(height: AppEspacio.md),
          FilledButton.icon(
            onPressed: _trabajando ? null : _aplicar,
            icon: const Icon(Icons.build_rounded),
            label: Text((estado?.intentosAplicacion ?? 0) > 0
                ? 'Seguir preparando'
                : 'Preparar la actualización'),
          ),
        ]);
      case FaseDescarga.aplicando:
        final progreso = _c.progresoAplicacionEnCurso;
        hijos.addAll([
          LinearProgressIndicator(value: progreso),
          const SizedBox(height: AppEspacio.sm),
          Text(progreso == null
              ? 'Preparando la actualización…'
              : 'Preparando la actualización… '
                  '${(progreso * 100).round()} %'),
          const SizedBox(height: AppEspacio.sm),
          Text(
            'Todo pasa dentro del teléfono: no consume datos.',
            style: AppTexto.cuerpo
                .copyWith(color: AppColores.textoSecundario(context)),
          ),
          const SizedBox(height: AppEspacio.md),
          OutlinedButton.icon(
            onPressed: () => _c.cancelarAplicacion(),
            icon: const Icon(Icons.close_rounded),
            label: const Text('Cancelar preparación'),
          ),
        ]);
      case FaseDescarga.verificando:
        hijos.addAll(const [
          Row(children: [
            CircularProgressIndicator(),
            SizedBox(width: AppEspacio.md),
            Expanded(
                child: Text('Comprobando que el archivo es '
                    'exactamente el que se publicó…')),
          ]),
        ]);
      case FaseDescarga.lista:
        hijos.addAll([
          Text(
            'Ya está descargada y comprobada. Al instalar, '
            'Android pedirá confirmación: es el último paso.',
            style: AppTexto.cuerpo
                .copyWith(color: AppColores.textoSecundario(context)),
          ),
          const SizedBox(height: AppEspacio.md),
          FilledButton.icon(
            onPressed: _instalar,
            icon: const Icon(Icons.system_update_rounded),
            label: const Text('Instalar'),
          ),
        ]);
      case FaseDescarga.error:
        hijos.addAll([
          Text(_textoError(estado?.ultimoError),
              style: AppTexto.cuerpo.copyWith(
                  color: AppColores.errorTexto(context))),
          const SizedBox(height: AppEspacio.md),
          OutlinedButton.icon(
            onPressed: _trabajando ? null : () => _descargar(),
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Reintentar'),
          ),
        ]);
      case FaseDescarga.revocada:
        hijos.add(
          Text(
            'Esta actualización se retiró: ya no se puede '
            'instalar.',
            style: AppTexto.cuerpo
                .copyWith(color: AppColores.textoSecundario(context)),
          ),
        );
    }

    hijos.addAll([
      const SizedBox(height: AppEspacio.xl),
      _comoFunciona(),
      const SizedBox(height: AppEspacio.md),
      _notaRespaldoZip(),
    ]);
    return Column(
        crossAxisAlignment: CrossAxisAlignment.start, children: hijos);
  }

  /// «Cómo funciona», plegado: la explicación corta del
  /// flujo, sin ocupar la pantalla hasta que se pide.
  Widget _comoFunciona() {
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('Cómo funciona'),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            'La app descarga la actualización aquí dentro, la '
            'comprueba contra lo publicado y al final Android '
            'pide confirmación para instalarla encima: no se '
            'pierde ningún dato ni la sesión. Con la '
            'actualización ligera solo baja el cambio (mucho '
            'menos que la app entera) y el teléfono prepara '
            'la versión nueva sin gastar más datos. Si algo '
            'falla a mitad, lo bajado se conserva y la '
            'descarga sigue desde donde iba.',
            style: AppTexto.cuerpo
                .copyWith(color: AppColores.textoSecundario(context)),
          ),
        ),
      ],
    );
  }

  /// La nota del respaldo: el ZIP de siempre (la
  /// rectificación de Jc, 2026-12-03: sin Firebase).
  Widget _notaRespaldoZip() {
    return Text(
      'Respaldo: si no puedes bajarla desde aquí, la '
      'actualización también llega en el ZIP de siempre.',
      style: AppTexto.metadato
          .copyWith(color: AppColores.textoSecundario(context)),
    );
  }
}
