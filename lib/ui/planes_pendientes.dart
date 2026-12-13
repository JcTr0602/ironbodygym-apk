/// 1.42 · PLANES-INICIO: la lista de solicitudes de plan
/// nutricional sin atender, destino de la fila de Inicio
/// «Planes nutricionales pedidos». Tocar una abre a la
/// persona en su editor de plan por la navegación de
/// siempre (la de la pestaña Progreso en clientes y la de
/// Acciones en invitados); al volver, la lista se relee —
/// la solicitud atendida al guardar desaparece sola.
library;

import 'package:flutter/material.dart';

import '../app_log.dart';
import '../auth.dart';
import '../invitados.dart';
import '../permisos_entrenador.dart';
import '../planes_solicitudes.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'editor_plan_nutricional.dart';
import 'hoja_accion.dart';

class PlanesPendientesScreen extends StatefulWidget {
  /// Inyectables en tests: el lector y la apertura del
  /// editor. Null = servicio real y navegación real.
  final PlanesSolicitudesService? servicio;
  final Future<void> Function(
      BuildContext, SolicitudPlanPendiente)? alAbrir;

  /// 1.46 · G146-09: sonda del candado de visibilidad
  /// de los botones de IA. Null = la sonda real (dueño
  /// o foto de permisos cargada con can_edit_nutrition,
  /// ver [botonesIaVisibles]).
  final bool Function()? puedeEditarIa;

  const PlanesPendientesScreen(
      {super.key, this.servicio, this.alAbrir, this.puedeEditarIa});

  @override
  State<PlanesPendientesScreen> createState() =>
      _PlanesPendientesScreenState();
}

/// F3B-19 (1.48): el estado de una solicitud DICHO EN
/// PALABRAS, sin códigos internos (`iaEstado` crudo
/// nunca se pinta). PURO.
// 1.49 (A6d-20): los literales de estado de la IA, UNA
// sola definicion (antes repetidos en la agrupacion de
// _cuerpo, en estadoPlanEnPalabras y en _bloqueIa — la
// divergencia entre esas copias ya ocurrio una vez,
// ver A6d-30).
const String kEstadoIaPedido = 'pedido';
const String kEstadoIaArmando = 'armando';
const String kEstadoIaListo = 'listo';
const String kEstadoIaFallo = 'fallo';
const String kEstadoIaDescartado = 'descartado';
const String kEstadoIaAprobado = 'aprobado';

/// 1.50 A6d-30: el GRUPO de la lista al que va una
/// solicitud según su estado de IA. «Sin borrador todavía»
/// es SOLO para sin borrador (null) o estado desconocido:
/// fallo, descartado y aprobado tienen su propio grupo y
/// no se esconden bajo «sin borrador» (antes caían ahí).
String grupoPlanPorEstado(String? iaEstado) => switch (iaEstado) {
      kEstadoIaListo => 'Borrador listo para revisar',
      kEstadoIaPedido ||
      kEstadoIaArmando =>
        'Esperando a la IA',
      kEstadoIaFallo => 'La IA no pudo armar el borrador',
      kEstadoIaDescartado => 'Borrador descartado',
      kEstadoIaAprobado => 'Plan ya aprobado',
      _ => 'Sin borrador todavía',
    };

String estadoPlanEnPalabras(String? iaEstado) => switch (iaEstado) {
      null => 'Sin borrador todavía',
      kEstadoIaPedido => 'Esperando a la IA',
      kEstadoIaArmando => 'La IA está armando el borrador',
      kEstadoIaListo => 'Borrador listo para revisar',
      kEstadoIaFallo => 'La IA no pudo armar el borrador',
      kEstadoIaDescartado => 'Borrador descartado',
      kEstadoIaAprobado => 'Plan ya aprobado',
      _ => 'Sin borrador todavía',
    };

class _PlanesPendientesScreenState extends State<PlanesPendientesScreen> {
  late final PlanesSolicitudesService _svc =
      widget.servicio ?? PlanesSolicitudesService();
  List<SolicitudPlanPendiente> _lista = const [];
  bool _cargando = true;
  bool _error = false;

  // 1.50 (A6d-33): la causa real del último fallo de
  // carga, traducida por mensajeErrorPlanesIa — la
  // pantalla de error la enseña bajo la pista de conexión.
  String? _errorCausa;

  // 1.50 (A6d-32): acciones por solicitud en curso — la
  // guarda se toma ANTES del primer await y se libera en
  // finally: el doble toque ya no duplica el encargo a la
  // IA, el reenvío del aviso ni la apertura del editor.
  final Set<String> _accionesEnCurso = {};

  Future<void> _conGuardaAccion(
      String clave, Future<void> Function() cuerpo) async {
    if (!_accionesEnCurso.add(clave)) return;
    try {
      await cuerpo();
    } finally {
      _accionesEnCurso.remove(clave);
    }
  }

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() {
      _cargando = true;
      _error = false;
      _errorCausa = null;
    });
    try {
      final lista = await _svc.pendientes();
      if (!mounted) return;
      setState(() {
        _lista = lista;
        _cargando = false;
      });
    } catch (e) {
      // 1.50 (A6d-33): fuera el catch mudo — la causa se
      // registra y se ENSEÑA (mensajeErrorPlanesIa, la
      // traducción que el propio archivo ya usa en las
      // acciones), sin perder la pista de conexión.
      AppLog.error('planes', 'cargar_fallo', d: '$e');
      if (!mounted) return;
      setState(() {
        _cargando = false;
        _error = true;
        _errorCausa = mensajeErrorPlanesIa(e);
      });
    }
  }

  /// Abre el editor de plan de la persona. En invitados se
  /// resuelve antes si ya se convirtió (el editor abre
  /// bloqueado, como desde su ficha); si esa lectura falla,
  /// se abre sin la marca — el editor carga igual.
  Future<void> _abrirReal(SolicitudPlanPendiente s) =>
      _conGuardaAccion('abrir:${s.id}', () => _abrirRealFlujo(s));

  Future<void> _abrirRealFlujo(SolicitudPlanPendiente s) async {
    if (widget.alAbrir != null) {
      await widget.alAbrir!(context, s);
      return;
    }
    if (!mounted) return;
    final Widget editor;
    if (s.esInvitado) {
      var convertido = false;
      var nombre = s.nombre;
      try {
        final d = await InvitadosService().detalle(s.invitadoId!);
        convertido = d.estado == 'convertido';
        if (d.nombre.trim().isNotEmpty) nombre = d.nombre;
      } catch (_) {}
      if (!mounted) return;
      editor = EditorPlanNutricional.invitado(
        invitadoId: s.invitadoId!,
        nombreInvitado: nombre,
        invitadoConvertido: convertido,
        // 1.45 · IA-PLAN-145: la solicitud viaja al
        // editor para que pueda entrar en modo borrador.
        solicitudId: s.id,
        objetivoSolicitud: s.objetivo,
      );
    } else {
      editor = EditorPlanNutricional(
        clienteId: '${s.clienteId}',
        nombreCliente: s.nombre,
        solicitudId: s.id,
        objetivoSolicitud: s.objetivo,
      );
    }
    await Navigator.of(context)
        .push(RutaIron(builder: (_) => editor));
    // Al volver: si el plan se guardó, la solicitud quedó
    // atendida en el servidor y sale de la lista al releer.
    if (mounted) _cargar();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // F2C-06 (1.48): el AppBar de la casa, como el resto
      // de pantallas de esta zona.
      appBar: appBarIron( 'Planes pedidos'),
      body: _cuerpo(),
    );
  }

  // A6d-11: memo de la agrupacion y permiso del build.
  List<SolicitudPlanPendiente>? _listaMemoGruposPlanes;
  List<(String, List<SolicitudPlanPendiente>)>? _gruposMemoPlanes;
  bool? _puedeIaDelBuild;

  List<(String, List<SolicitudPlanPendiente>)> _gruposPlanes() {
    if (identical(_listaMemoGruposPlanes, _lista) &&
        _gruposMemoPlanes != null) {
      return _gruposMemoPlanes!;
    }
    // 1.50 A6d-30: los grupos salen de grupoPlanPorEstado
    // (fallo/descartado/aprobado fuera de «Sin borrador»).
    const ordenGrupos = [
      'Borrador listo para revisar',
      'Esperando a la IA',
      'La IA no pudo armar el borrador',
      'Borrador descartado',
      'Plan ya aprobado',
      'Sin borrador todavía',
    ];
    final grupos = <(String, List<SolicitudPlanPendiente>)>[
      for (final titulo in ordenGrupos)
        (
          titulo,
          [
            for (final s in _lista)
              if (grupoPlanPorEstado(s.iaEstado) == titulo) s
          ]
        ),
    ];
    _listaMemoGruposPlanes = _lista;
    _gruposMemoPlanes = grupos;
    return grupos;
  }

  Widget _cuerpo() {
    if (_cargando) {
      // F2C-06 (1.48): carga con texto, no un spinner desnudo.
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: AppEspacio.md),
            Text('Cargando solicitudes…', style: AppTexto.secundario),
          ],
        ),
      );
    }
    if (_error) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppEspacio.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off_rounded,
                  size: 40, color: AppColores.alerta),
              const SizedBox(height: AppEspacio.md),
              const Text(
                'No se pudieron cargar las solicitudes. '
                'Revisa la conexión.',
                textAlign: TextAlign.center,
                style: AppTexto.cuerpo,
              ),
              // 1.50 (A6d-33): la causa real, si la hay.
              if (_errorCausa != null) ...[
                const SizedBox(height: AppEspacio.xs),
                Text(
                  _errorCausa!,
                  textAlign: TextAlign.center,
                  style: AppTexto.secundario,
                ),
              ],
              const SizedBox(height: AppEspacio.md),
              FilledButton(
                onPressed: _cargar,
                child: const Text('Reintentar'),
              ),
            ],
          ),
        ),
      );
    }
    if (_lista.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppEspacio.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.check_circle_rounded,
                  size: 40, color: AppColores.exito),
              const SizedBox(height: AppEspacio.md),
              const Text(
                'Sin solicitudes de plan pendientes',
                textAlign: TextAlign.center,
                style: AppTexto.subtitulo,
              ),
            ],
          ),
        ),
      );
    }
    // P-GES-70: bandeja viva por SECCIONES DE ACCIÓN — lo
    // que ya se puede revisar va primero; lo que espera a la
    // IA y lo que aún no tiene borrador van después, cada
    // grupo con su conteo.
    // 1.49 (A6d-11): la agrupacion se memoiza por
    // identidad de la lista (antes x3 recorridos por
    // build) y el permiso de IA se lee UNA vez por build
    // para todas las filas (antes _puedeEditarIa, con su
    // sonda de AuthService, se evaluaba por fila).
    final listas = _gruposPlanes();
    _puedeIaDelBuild = _puedeEditarIa;
    // 1.49 (A6d-11): ListView.builder con piezas
    // perezosas — antes todas las filas se construian en
    // cada build. Mismo orden: cabecera, grupos y filas.
    final piezas = <Widget Function()>[
      () => Text(
            _lista.length == 1
                ? '1 solicitud sin atender'
                : '${_lista.length} solicitudes sin atender',
            style: AppTexto.subtitulo,
          ),
      () => const SizedBox(height: AppEspacio.md),
      for (final (titulo, grupo) in listas)
        if (grupo.isNotEmpty) ...[
          () => Padding(
                padding: const EdgeInsets.only(
                    top: AppEspacio.sm, bottom: AppEspacio.xs),
                child: Text('$titulo · ${grupo.length}',
                    style: AppTexto.secundario
                        .copyWith(fontWeight: FontWeight.w700)),
              ),
          for (final s in grupo) ...[
            () => _fila(s),
            () => const SizedBox(height: AppEspacio.sm),
          ],
        ],
    ];
    return ListView.builder(
      padding: const EdgeInsets.all(AppEspacio.lg),
      itemCount: piezas.length,
      itemBuilder: (context, i) => piezas[i](),
    );
  }

  Widget _fila(SolicitudPlanPendiente s) {
    final tipo = s.rotuloTipo;
    final objetivo = s.objetivo?.trim() ?? '';
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            // F3B-19 (1.48): tocar abre la VENTANA de la
            // solicitud (objetivo completo, estado en
            // palabras y las acciones al pie); el editor
            // se abre desde su acción, como antes.
            onTap: () => _abrirDetalle(s),
            child: Row(
              children: [
                Icon(Icons.restaurant_menu_rounded,
                    color: AppColores.exito),
                const SizedBox(width: AppEspacio.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.nombre,
                          style: AppTexto.cuerpo
                              .copyWith(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(
                        [
                          s.esInvitado ? 'Invitado' : 'Cliente',
                          if (tipo != null) tipo,
                          'pidió ${hace(s.creadoEn)}',
                        ].join(' · '),
                        style: AppTexto.secundario,
                      ),
                      if (objetivo.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          // F3B-19 (1.48): en la fila el
                          // objetivo se lee hasta TRES
                          // líneas; el texto completo vive
                          // en la ventana de detalle al tocar
                          // (sustituye el «entero en la fila»
                          // de F2C-06 para esta cola).
                          objetivo,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: AppTexto.secundario,
                        ),
                      ],
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded),
              ],
            ),
          ),
          // 1.45 · IA-PLAN-145: la línea del borrador de
          // IA de esta solicitud (o su botón de encargo).
          ..._bloqueIa(s),
        ],
      ),
    );
  }

  /// F3B-19 (1.48): la ventana de detalle de la
  /// solicitud — objetivo COMPLETO, estado sin códigos,
  /// metadatos reales y las acciones existentes al pie.
  /// (La solicitud no trae precio en su modelo: no se
  /// pinta ninguno, en vez de inventarlo.)
  Future<void> _abrirDetalle(SolicitudPlanPendiente s) async {
    final objetivo = s.objetivo?.trim() ?? '';
    final tipo = s.rotuloTipo;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => HojaAccion(
        titulo: s.nombre,
        icono: Icons.restaurant_menu_rounded,
        cuerpo: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              [
                s.esInvitado ? 'Invitado' : 'Cliente',
                if (tipo != null) tipo,
                'pidió ${hace(s.creadoEn)}',
              ].join(' · '),
              style: AppTexto.secundario,
            ),
            const SizedBox(height: AppEspacio.sm),
            Text('Estado: ${estadoPlanEnPalabras(s.iaEstado)}',
                style: AppTexto.cuerpo
                    .copyWith(fontWeight: FontWeight.w600)),
            if (objetivo.isNotEmpty) ...[
              const SizedBox(height: AppEspacio.sm),
              const Text('Objetivo', style: AppTexto.subtitulo),
              const SizedBox(height: AppEspacio.xs),
              Text(objetivo, style: AppTexto.cuerpo),
            ],
          ],
        ),
        pie: BotonPrimario(
          texto: 'Hacer el plan',
          icono: Icons.restaurant_menu_rounded,
          onPressed: () {
            Navigator.of(ctx).pop();
            _abrirReal(s);
          },
        ),
      ),
    );
  }

  /// 1.46 · G146-09: la sonda real del candado de
  /// visibilidad de los botones de IA. Sin sesión
  /// verificable (arranque sin inicializar) no se
  /// ofrece ningún botón: la puerta dura es el
  /// servidor y un botón que rebota con «Revisa la
  /// conexión» es peor que ningún botón.
  bool get _puedeEditarIa {
    final sonda = widget.puedeEditarIa;
    if (sonda != null) return sonda();
    try {
      return botonesIaVisibles(
        esDueno: AuthService().isOwner,
        permisosCargados: PermisosEntrenador().cargado,
        canEditNutrition: PermisosEntrenador().canEditNutrition,
      );
    } catch (_) {
      return false;
    }
  }

  /// El bloque de IA de la fila, según el estado del
  /// borrador (textos de la spec §6): sin borrador, el
  /// botón de encargo; con borrador, su estado en una
  /// línea propia; en fallo, el motivo y «Reintentar»;
  /// tras descartar, el camino de vuelta a encargar
  /// (G146-04). Los BOTONES solo se pintan con el
  /// permiso de editar nutrición verificado (G146-09):
  /// el estado se sigue leyendo sin él.
  List<Widget> _bloqueIa(SolicitudPlanPendiente s) {
    final estado = s.iaEstado;
    // A6d-11: el permiso calculado una vez en _cuerpo.
    final puede = _puedeIaDelBuild ?? _puedeEditarIa;
    if (estado == null) {
      if (!puede) return const [];
      return [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => _pedirIa(s),
            icon: const Icon(Icons.auto_awesome_rounded, size: 18),
            label: const Text('Realizar con IA'),
          ),
        ),
      ];
    }
    final (texto, destacado) = switch (estado) {
      kEstadoIaPedido => (
          'Plan encargado a la IA · esperando turno'
              '${s.iaEn != null ? ' · ${hace(s.iaEn)}' : ''}',
          false
        ),
      kEstadoIaArmando => (
          'Armando el plan…'
              '${s.iaEn != null ? ' · ${hace(s.iaEn)}' : ''}',
          false
        ),
      kEstadoIaListo => ('✨ Borrador de IA listo para revisar', true),
      kEstadoIaFallo => (
          'La IA no pudo armarlo: ${s.iaError ?? 'sin motivo'}',
          false
        ),
      // 1.46 · G146-04 (S-07): el descartado deja de ser
      // un callejón — el servidor y la spec ya permitían
      // volver a encargar; faltaba el botón.
      kEstadoIaDescartado => (
          'Borrador descartado: puedes volver a encargarlo '
              'o escribir el plan a mano',
          false
        ),
      kEstadoIaAprobado => ('Plan hecho con IA y aprobado', false),
      // 1.50 A6d-30: nunca el código crudo — las palabras
      // de estadoPlanEnPalabras.
      _ => (estadoPlanEnPalabras(estado), false),
    };
    return [
      const SizedBox(height: AppEspacio.xs),
      Row(
        children: [
          Expanded(
            child: Text(
              texto,
              style: AppTexto.secundario.copyWith(
                color: estado == kEstadoIaFallo
                    ? AppColores.alerta
                    : destacado
                        ? AppColores.exito
                        : null,
                fontWeight:
                    destacado ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ),
          if (puede && estado == kEstadoIaFallo)
            TextButton(
              onPressed: () => _pedirIa(s),
              child: const Text('Reintentar'),
            ),
          if (puede && estado == kEstadoIaDescartado)
            TextButton(
              onPressed: () => _pedirIa(s),
              child: const Text('Realizar con IA'),
            ),
        ],
      ),
      // 1.46 · G146-07 (S-11): si el aviso de WhatsApp
      // de un borrador ya aprobado falló, la fila lo
      // dice y ofrece el reenvío (un toque del staff =
      // el permiso de ese envío, spec §7).
      if (s.avisoEstado == 'fallido') ...[
        const SizedBox(height: AppEspacio.xs),
        Row(
          children: [
            Expanded(
              child: Text(
                'El aviso de WhatsApp al aprobar falló',
                style: AppTexto.secundario
                    .copyWith(color: AppColores.alerta),
              ),
            ),
            if (puede)
              TextButton(
                onPressed: () => _reenviarAviso(s),
                child: const Text('Reenviar aviso'),
              ),
          ],
        ),
      ],
    ];
  }

  /// 1.46 · G146-07: el reenvío del aviso fallido. La
  /// RPC lo deja otra vez en `pendiente` y el enviador
  /// de la VM lo despacha en su próxima pasada.
  Future<void> _reenviarAviso(SolicitudPlanPendiente s) =>
      _conGuardaAccion('aviso:${s.id}', () => _reenviarAvisoFlujo(s));

  Future<void> _reenviarAvisoFlujo(SolicitudPlanPendiente s) async {
    try {
      await _svc.planIaAvisoReenviar(s.id);
      if (mounted) {
        mostrarSnack(context, 'Aviso marcado para reenvío.',
            significado: SignificadoChip.exito);
        _cargar();
      }
    } catch (e) {
      if (mounted) {
        mostrarSnack(
            context,
            'No se pudo reenviar el aviso. '
            '${mensajeErrorPlanesIa(e)}',
            significado: SignificadoChip.error);
      }
    }
  }

  /// El diálogo del encargo (spec §6): confirma y trae
  /// el interruptor «Avisar por WhatsApp cuando se
  /// apruebe», APAGADO por defecto — se enciende a mano
  /// por caso. En un invitado ya convertido no se
  /// ofrece: su plan se atiende por la vía de cliente.
  Future<void> _pedirIa(SolicitudPlanPendiente s) =>
      _conGuardaAccion('ia:${s.id}', () => _pedirIaFlujo(s));

  Future<void> _pedirIaFlujo(SolicitudPlanPendiente s) async {
    if (s.esInvitado) {
      try {
        final d = await InvitadosService().detalle(s.invitadoId!);
        if (d.estado == 'convertido') {
          if (mounted) {
            mostrarSnack(
                context,
                'Este invitado ya es cliente: su plan se '
                'atiende desde su ficha.',
                significado: SignificadoChip.alerta);
          }
          return;
        }
      } catch (_) {
        // Sin la lectura no se afirma la conversión: el
        // encargo sigue (la puerta real es el servidor).
      }
    }
    if (!mounted) return;
    var aviso = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Realizar con IA'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'La IA armará un borrador del plan de '
                '${s.nombre} con los datos de su solicitud. '
                'Tú lo revisas y lo apruebas al guardar en '
                'el editor; nada se aplica solo.',
                style: AppTexto.secundario,
              ),
              const SizedBox(height: AppEspacio.md),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                    'Avisar por WhatsApp cuando se apruebe'),
                value: aviso,
                onChanged: (v) => setLocal(() => aviso = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Encargar'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await _svc.planIaPedir(s.id, avisoWa: aviso);
      if (mounted) {
        mostrarSnack(context, 'Plan encargado a la IA.',
            significado: SignificadoChip.exito);
        _cargar();
      }
    } catch (e) {
      // 1.46 · G146-09: el error con su nombre (permiso,
      // ya atendida, convertido…) en vez del disfraz de
      // conexión de siempre.
      if (mounted) {
        mostrarSnack(
            context,
            'No se pudo encargar el plan. '
            '${mensajeErrorPlanesIa(e)}',
            significado: SignificadoChip.error);
      }
    }
  }
}
