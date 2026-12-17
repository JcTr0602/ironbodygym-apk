// lib/ui/control_acceso.dart
// v1.4.0 Paso 2 (propuesta 1): fusión de "Usuarios APK", "Permisos de
// Entrenadores", "Accesos App Clientes" y "Adopción" en una sola
// sección "Control de Acceso" con pestañas Entrenadores | Clientes.
// Solo dueño. Fase C de Argón (gráficos/rankings/plantillas) → v1.4.1;
// aquí van las tarjetas de conteo filtrables y el WhatsApp (máx. 40).
// v1.6.0 (pedido de Jc): la zona pasa a llamarse «Usuarios» e integra
// la bandeja de Invitados como tercera pestaña: Entrenadores,
// Clientes e Invitados se gestionan en un mismo sitio.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../acceso_app_cache.dart';
import '../app_log.dart';
import '../auth.dart';
import '../errores_sync.dart';
import '../localdb.dart';
import '../perfil.dart';
import '../tiempo.dart';
import '../negocio.dart'
    show tiempoRelativo, normalizarTelefonoWaMe, mensajePinAcceso;
import 'acciones_acceso.dart';
import 'app_bar.dart';
import 'campana_wa.dart';
import 'estadisticas_adopcion.dart';
import 'diseno.dart';
import 'ficha_acceso.dart';
import 'invitados.dart';
import 'modal_pin_acceso.dart';
import 'panel_permisos.dart';
import 'turnos_hub.dart';
import 'usuarios.dart';
import 'componentes.dart';

/// 1.32 (H-RPC-1, Corte A): un resultado de la generación
/// masiva SOLO cuenta como generado si trae un PIN real. La
/// RPC individual devuelve la omisión deliberada (conversión
/// con vale vivo) como `{ok:true, omitido:true, pin_temporal:
/// NULL}` y la masiva viva la traduce a `ok:false, omitido:
/// true`; la app no puede fiarse del `ok` a secas: un resultado
/// sin PIN jamás sale de «sin acceso» ni se pinta como PIN
/// («PIN: null» en el diálogo y en el WhatsApp, con el cliente
/// fuera del radar, era el defecto).
bool resultadoMasivoEsGenerado(Map<String, dynamic> r) =>
    r['ok'] == true &&
    r['omitido'] != true &&
    '${r['pin_temporal'] ?? ''}'.trim().isNotEmpty;

/// 1.32 (H-RPC-1): el resultado es una OMISIÓN deliberada del
/// servidor (o un ok sin PIN, que a efectos de pantalla es lo
/// mismo: no hay acceso nuevo que entregar): se enseña con su
/// motivo/mensaje, no como error ni como PIN.
bool resultadoMasivoEsOmitido(Map<String, dynamic> r) =>
    r['omitido'] == true ||
    (r['ok'] == true && !resultadoMasivoEsGenerado(r));

/// 1.32 (H-RPC-1): los ids que la masiva SÍ generó (con PIN):
/// son los únicos que salen de la lista «sin acceso» y de la
/// selección tras el lote.
Set<int> idsGeneradosMasivos(List<Map<String, dynamic>> resultados) =>
    resultados
        .where(resultadoMasivoEsGenerado)
        .map((r) => int.tryParse('${r['cliente_id']}'))
        .whereType<int>()
        .toSet();

/// 1.39 (corr139-g6 nº42): el resumen VERDAD de un lote
/// masivo — generados con PIN, omitidos deliberados y con
/// error — para que el diálogo de resultados diga lo que
/// pasó y no un «listo» genérico: con la lista de
/// resultados VACÍA (la RPC no devolvió a nadie) no hay
/// nada que celebrar ni PIN alguno que entregar. Puro.
({int generados, int omitidos, int errores}) resumenResultadosMasivos(
    List<Map<String, dynamic>> resultados) {
  var generados = 0, omitidos = 0, errores = 0;
  for (final r in resultados) {
    if (resultadoMasivoEsGenerado(r)) {
      generados++;
    } else if (resultadoMasivoEsOmitido(r)) {
      omitidos++;
    } else {
      errores++;
    }
  }
  return (generados: generados, omitidos: omitidos, errores: errores);
}

/// 1.39 (corr139-g6b · G6-09): los PINs EN CLARO de un lote
/// masivo — solo los generados con PIN real (los omitidos y
/// los errores no traen ninguno). Es el conjunto que el
/// diálogo de resultados protege: ventana segura mientras
/// se enseña y limpieza del portapapeles al cerrar si aún
/// contiene uno de ellos. Puro.
Set<String> pinsGeneradosMasivos(
        List<Map<String, dynamic>> resultados) =>
    resultados
        .where(resultadoMasivoEsGenerado)
        .map((r) => '${r['pin_temporal']}'.trim())
        .where((p) => p.isNotEmpty)
        .toSet();

/// 1.39 (corr139-g6b · G6-09): al cerrar el diálogo de
/// resultados masivos, ningún PIN del lote queda en el
/// portapapeles del sistema (pegable en cualquier app) —
/// la misma regla del modal individual (R5-M2-6), ampliada
/// al lote: solo se limpia si lo que hay ES uno de estos
/// PINs; lo que el usuario haya copiado después no se toca.
/// Falla en silencio: cerrar nunca se bloquea por esto.
Future<void> limpiarPinsDelPortapapeles(Set<String> pins) async {
  if (pins.isEmpty) return;
  try {
    final datos = await Clipboard.getData('text/plain');
    if (datos?.text != null && pins.contains(datos!.text)) {
      await Clipboard.setData(const ClipboardData(text: ''));
    }
  } catch (_) {}
}

/// 1.39 (nº42): la frase del resumen del lote, en llano.
String textoResumenMasivo(List<Map<String, dynamic>> resultados) {
  final r = resumenResultadosMasivos(resultados);
  final partes = <String>[
    r.generados == 1
        ? '1 PIN generado'
        : '${r.generados} PINs generados',
    if (r.omitidos > 0)
      r.omitidos == 1 ? '1 omitido' : '${r.omitidos} omitidos',
    if (r.errores > 0)
      r.errores == 1 ? '1 con error' : '${r.errores} con error',
  ];
  return partes.join(' · ');
}

class ControlAccesoScreen extends StatelessWidget {
  const ControlAccesoScreen({super.key});

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      // F2D-32 (083-14): la misma cabecera que ve el dueño
      // y la denegación CON SALIDA — no un Center pelado sin
      // camino de vuelta.
      return Scaffold(
        appBar: appBarIron( 'Usuarios'),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppEspacio.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Solo el dueño puede gestionar los accesos.',
                  textAlign: TextAlign.center,
                  style: AppTexto.cuerpo,
                ),
                const SizedBox(height: AppEspacio.md),
                BotonSecundario(
                  texto: 'Volver',
                  icono: Icons.arrow_back_rounded,
                  expandido: false,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: appBarIron( 'Usuarios',
          acciones: [
            // v1.6.0 (Jc): una sola puerta «Turnos» (hub con el
            // plan semanal, los ajustes por fecha y la línea de
            // precedencia). Antes esto abría solo «Turnos manuales».
            IconButton(
              icon: const Icon(Icons.calendar_month_rounded),
              tooltip: 'Turnos',
              onPressed: () => Navigator.of(context).push(
                RutaIron(
                  builder: (_) => const TurnosHubScreen(),
                ),
              ),
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(icon: Icon(Icons.sports_rounded, size: 18), text: 'Entrenadores'),
              Tab(icon: Icon(Icons.people_rounded, size: 18), text: 'Clientes'),
              Tab(
                  icon: Icon(Icons.person_add_rounded, size: 18),
                  text: 'Invitados'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            // ---- Pestaña Entrenadores: usuarios APK + permisos ----
            Column(
              children: [
                // 1.25 T29: la puerta a Usuarios ni se ofrece
                // sin ser dueño (visibilidad = ocultar; la
                // pantalla además trae su guarda de vista).
                if (AuthService().isOwner)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                      AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
                  child: Tarjeta(padding: EdgeInsets.zero, child: ListTile(
                      leading: Icon(Icons.manage_accounts_rounded,
                          color: AppColores.textoSecundario(context)),
                      title: const Text('Usuarios APK'),
                      subtitle: const Text(
                          'Cuentas de entrenadores: crear, contraseña, bloquear'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.of(context).push(
                        RutaIron(
                          builder: (_) => const UsuariosScreen(),
                        ),
                      ),
                    )),
                ),
                const Expanded(child: PanelPermisos(embebido: true)),
              ],
            ),
            // ---- Pestaña Clientes ----
            const AccesosClientesTab(),
            // ---- Pestaña Invitados (v1.6.0): la bandeja de siempre,
            // embebida y con todas sus funciones ----
            const InvitadosScreen(embebido: true),
          ],
        ),
      ),
    );
  }
}

// =====================================================================
// Pestaña Clientes
// =====================================================================

class _SinAcceso {
  final int clienteId;
  final String nombre;
  final String telefono;
  _SinAcceso(this.clienteId, this.nombre, this.telefono);
}

class AccesosClientesTab extends StatefulWidget {
  const AccesosClientesTab({super.key});

  @override
  State<AccesosClientesTab> createState() => _AccesosClientesTabState();
}

class _AccesosClientesTabState extends State<AccesosClientesTab> {
  bool _cargando = true;
  // Yunque R3-M6-3: generación de carga — una recarga
  // posterior descarta el pintado en dos fases de la
  // anterior (mismo patrón que el resto de la app).
  int _genCarga = 0;

  @override
  void dispose() {
    _busquedaCtrl.dispose();
    super.dispose();
  }
  // Auditoría OpenCode 2026-10-20: distinguir "sin clientes
  // pendientes" de "no se pudo consultar" (offline no es éxito).
  bool _sinAccesoFallo = false;
  // v1.7.0: ids de Cuentas a la Casa (espejo local) para el
  // distintivo dorado: la Casa pasa siempre por Control de Acceso.
  Set<int> _casaIds = {};
  // PINs de la última generación masiva, vivos en memoria hasta que
  // el dueño confirme que los entregó (si cierra el diálogo por
  // error, puede reabrirlo; si la app muere, se resetea cada PIN).
  List<Map<String, dynamic>>? _ultimosResultados;
  String? _error;
  List<_SinAcceso> _sinAcceso = [];

  // Filtros (propuestas 12-23)
  String _vista = 'todos'; // todos|activos|nunca|7d|bloqueados|revocados|sinacceso
  String _busqueda = '';
  // Pasada 2 de Argón (1.20): el buscador necesita controlador
  // para que «Limpiar» borre también el texto visible.
  final _busquedaCtrl = TextEditingController();
  String _orden = 'ultimo'; // ultimo|nombre|activacion
  bool _soloPinPendiente = false;
  bool _soloInactivos30 = false;

  // Selección múltiple para generación masiva (máx. 40)
  final Set<int> _seleccion = {};

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  String _normalizar(String s) {
    // 1.49 (A10-01·h): los patrones se compilan una vez
    // (antes: 5 RegExp nuevos por nombre normalizado, y la
    // normalización corre por cliente en cada filtro/orden).
    var n = s.toLowerCase();
    n = n.replaceAll(_reVocalA, 'a');
    n = n.replaceAll(_reVocalE, 'e');
    n = n.replaceAll(_reVocalI, 'i');
    n = n.replaceAll(_reVocalO, 'o');
    n = n.replaceAll(_reVocalU, 'u');
    n = n.replaceAll('ñ', 'n');
    return n;
  }

  static final _reVocalA = RegExp(r'[áàäâ]');
  static final _reVocalE = RegExp(r'[éèëê]');
  static final _reVocalI = RegExp(r'[íìïî]');
  static final _reVocalO = RegExp(r'[óòöô]');
  static final _reVocalU = RegExp(r'[úùüû]');
  static final _reNoDigitos = RegExp(r'[^0-9]');

  Future<void> _cargar() async {
    // Lote 1 Argón: sin dueño no se dispara el RPC.
    if (!AuthService().isOwner) return;
    final gen = ++_genCarga;
    // F2D-33 (084-05): recargar conserva la lista y el
    // scroll — el estado de carga solo aparece si aún no
    // hay foto que pintar.
    setState(() {
      _cargando = !AccesoAppCache.instance.cargado;
      _error = null;
    });
    // Yunque R3-M6-3: si la caché ya tiene foto (memoria o
    // persistida de la sesión), se pinta YA con ella y la
    // carga de red enriquece detrás: antes el primer pintado
    // esperaba en serie la caché (hasta 10 s) y la RPC de
    // sin-acceso (12 s), con la lista ya en el teléfono.
    final cache = AccesoAppCache.instance;
    await cache.restaurarPersistidoSiFalta();
    if (!mounted || gen != _genCarga) return;
    if (cache.cargado) {
      setState(() => _cargando = false);
    }
    // A10-06·h (OPT): la carga de red de la caché, la RPC
    // de sin-acceso y las cuentas de la casa son
    // INDEPENDIENTES: se lanzan a la vez y se esperan en el
    // orden de siempre (antes iban en serie: caché 10 s +
    // RPC 12 s + espejo local, sumando latencias). El
    // estado/error final es el mismo; solo cambia el
    // tiempo hasta disponer de cada dato.
    final fCache = cache.cargar();
    final fSinAcceso = () async {
      try {
        // Autoauditoría 1.22 #2: lectura con timeout (12 s).
        final res = await Supabase.instance.client
            .rpc('clientes_sin_acceso')
            .timeout(const Duration(seconds: 12));
        return (
          lista: ((res as List?) ?? []).map((e) {
            final m = Map<String, dynamic>.from(e as Map);
            return _SinAcceso(
              int.tryParse('${m['cliente_id'] ?? ''}') ?? 0,
              '${m['nombre'] ?? ''}',
              '${m['telefono'] ?? ''}',
            );
          }).where((c) => c.clienteId > 0).toList(),
          fallo: false,
        );
      } catch (_) {
        // Sin conexión: la lista queda como estaba y se marca
        // el fallo para NO mostrar "todos tienen acceso" como
        // si fuera un hecho.
        return (lista: null, fallo: true);
      }
    }();
    final fCasa = () async {
      try {
        return await LocalDb.instance.idsCuentasCasa();
      } catch (_) {
        // Sin espejo local disponible: nadie se marca (fail-safe).
        return null;
      }
    }();
    final ok = await fCache;
    // 1.36 H-C2 (136-881): una carga superada no sigue
    // escribiendo estado tras sus awaits.
    if (!mounted || gen != _genCarga) return;
    // 1.39 (corr139-g6 nº43 · G6-05 pata a): los resultados
    // de cada await se guardan en LOCALES y solo se asignan
    // a los campos tras comprobar la generación DESPUÉS de
    // ese await: antes _sinAcceso/_sinAccesoFallo/_casaIds
    // se escribían aunque la carga ya estuviera superada, y
    // la siguiente pintura usaba los datos de la recarga
    // vieja (la guarda solo protegía el setState final).
    final resSin = await fSinAcceso;
    final nuevosSinAcceso = resSin.lista;
    final falloSinAcceso = resSin.fallo;
    if (!mounted || gen != _genCarga) return;
    if (nuevosSinAcceso != null) {
      _sinAcceso = nuevosSinAcceso;
      _sinAccesoFallo = false;
    } else if (falloSinAcceso) {
      _sinAccesoFallo = true;
    }
    final nuevosCasaIds = await fCasa;
    if (!mounted || gen != _genCarga) return;
    if (nuevosCasaIds != null) _casaIds = nuevosCasaIds;
    // 136-881: el setState final también exige ser la
    // generación vigente, no solo estar montado.
    if (mounted && gen == _genCarga) {
      setState(() {
        _cargando = false;
        if (!ok && !AccesoAppCache.instance.cargado) {
          _error = 'Sin conexión. No se pudo cargar la lista.';
        }
      });
    }
  }

  // 1.49 (A10-01·h): la consulta normalizada y sus dígitos
  // se calculan UNA vez por pasada de filtrado y se pasan
  // hechos (antes: _normalizar(_busqueda) y el RegExp de
  // dígitos se rehacían por cada cliente comprobado).
  bool _coincideBusqueda(
      String nombre, String telefono, String q, String qDig) {
    if (_busqueda.isEmpty) return true;
    if (_normalizar(nombre).contains(q)) return true;
    if (qDig.isEmpty) return false;
    return telefono.replaceAll(_reNoDigitos, '').contains(qDig);
  }

  ({String q, String qDig}) get _consultaNorm {
    final q = _normalizar(_busqueda);
    return (q: q, qDig: q.replaceAll(_reNoDigitos, ''));
  }

  List<AccesoCliente> _filtrarAccesos(List<AccesoCliente> todos) {
    final ahora = ahoraHabana();
    final consulta = _consultaNorm;
    var lista = todos.where((a) {
      if (!_coincideBusqueda(
          a.nombre, a.telefono, consulta.q, consulta.qDig)) {
        return false;
      }
      switch (_vista) {
        case 'activos':
          if (a.estado != 'activo') return false;
          break;
        case 'nunca':
          if (!(a.activo && a.ultimoAccesoEn == null)) return false;
          break;
        case '7d':
          if (!(a.activo &&
              a.ultimoAccesoEn != null &&
              ahora.difference(a.ultimoAccesoEn!).inDays < 7)) {
            return false;
          }
          break;
        case 'bloqueados':
          if (a.estado != 'bloqueado') return false;
          break;
        case 'revocados':
          if (a.estado != 'revocado') return false;
          break;
      }
      if (_soloPinPendiente && !a.pinPendiente) return false;
      if (_soloInactivos30) {
        final inactivo = a.ultimoAccesoEn == null ||
            ahora.difference(a.ultimoAccesoEn!).inDays >= 30;
        if (!inactivo) return false;
      }
      return true;
    }).toList();

    switch (_orden) {
      case 'nombre':
        // 1.49 (A10-01·h): decorate-sort — el nombre
        // normalizado se calcula una vez por acceso, no dos
        // veces por comparación.
        final decorados = <({AccesoCliente a, String nombre})>[
          for (final a in lista) (a: a, nombre: _normalizar(a.nombre)),
        ];
        decorados
            .sort((x, y) => x.nombre.compareTo(y.nombre));
        lista = [for (final d in decorados) d.a];
        break;
      case 'activacion':
        lista.sort((a, b) => (b.createdAt ?? DateTime(2000))
            .compareTo(a.createdAt ?? DateTime(2000)));
        break;
      default: // ultimo acceso, más reciente primero; nunca = al final
        lista.sort((a, b) {
          if (a.ultimoAccesoEn == null && b.ultimoAccesoEn == null) return 0;
          if (a.ultimoAccesoEn == null) return 1;
          if (b.ultimoAccesoEn == null) return -1;
          return b.ultimoAccesoEn!.compareTo(a.ultimoAccesoEn!);
        });
    }
    return lista;
  }

  // 1.34 (C-48 · G-06): resumen del botón «Filtrar» — nombra
  // los interruptores activos; sin nada activo, «Filtrar» a
  // secas. La gramática vive en resumenFiltrosAccesoTxt.
  String _resumenFiltrosAcceso() => resumenFiltrosAccesoTxt(
      soloPinPendiente: _soloPinPendiente,
      soloInactivos30: _soloInactivos30);

  Widget _botonFiltrosAcceso() {
    return OutlinedButton.icon(
      icon: const Icon(IconosCasa.filtros, size: 16),
      // Yunque 1.34 (C2-5): resumen a 2 líneas (ver Auditoría).
      label: Text(_resumenFiltrosAcceso(),
          style: AppTexto.metadato,
          maxLines: 2,
          overflow: TextOverflow.ellipsis),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(
            horizontal: AppEspacio.md, vertical: AppEspacio.sm),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadio.lg),
        ),
      ),
      onPressed: _abrirFiltrosAcceso,
    );
  }

  Future<void> _abrirFiltrosAcceso() async {
    final r = await showModalBottomSheet<({bool pin, bool inactivos})>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(AppRadio.xl)),
      ),
      builder: (ctx) => _HojaFiltrosAcceso(
        pinPendiente: _soloPinPendiente,
        inactivos30: _soloInactivos30,
      ),
    );
    if (r == null || !mounted) return;
    setState(() {
      _soloPinPendiente = r.pin;
      _soloInactivos30 = r.inactivos;
    });
  }

  bool get _hayFiltros =>
      _vista != 'todos' ||
      _busqueda.isNotEmpty ||
      _soloPinPendiente ||
      _soloInactivos30;

  void _limpiarFiltros() {
    _busquedaCtrl.clear();
    setState(() {
      _vista = 'todos';
      _busqueda = '';
      _soloPinPendiente = false;
      _soloInactivos30 = false;
      _seleccion.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    // Lote 1 Argón: la pestaña es pública y puede montarse fuera del
    // hub (que es el único gate hoy). Defensa propia: sin dueño no
    // se muestra nada ni se dispara ningún RPC.
    if (!AuthService().isOwner) {
      return const Center(
        child: Text('Solo el dueño puede gestionar los accesos.'),
      );
    }
    return Column(
      children: [
        // UI136-02: sin SyncBanner propio — el estado de sync
        // se dice una sola vez, en el marco (Regla 6).
        Expanded(
          child: _cargando
              ? const EstadoCargando(texto: 'Cargando control de acceso…')
              : _error != null
                  // F2D-33 (084-04): el error general usa el
                  // mismo EstadoError del sistema que las
                  // demás vistas, no un Center artesanal.
                  ? EstadoError(
                      titulo: 'No se pudo cargar el control de acceso',
                      detalle: _error!,
                      onReintentar: _cargar,
                    )
                  : _contenido(),
        ),
      ],
    );
  }

  Widget _contenido() {
    final todos = AccesoAppCache.instance.todos ?? [];
    final ahora = ahoraHabana();
    final activos = todos.where((a) => a.estado == 'activo').length;
    final nunca = todos
        .where((a) => a.activo && a.ultimoAccesoEn == null)
        .length;
    final ult7 = todos
        .where((a) =>
            a.activo &&
            a.ultimoAccesoEn != null &&
            ahora.difference(a.ultimoAccesoEn!).inDays < 7)
        .length;
    final bloqueados = todos.where((a) => a.estado == 'bloqueado').length;
    final revocados = todos.where((a) => a.estado == 'revocado').length;

    // 1.49 (A10-01·h): en la vista «sin acceso» la lista de
    // accesos filtrada no se pinta ni se cuenta (el contador
    // enseña la de sin-acceso): no se calcula. _filtrarAccesos
    // es puro, así que saltarlo no cambia nada visible.
    final filtrados = _vista == 'sinacceso'
        ? const <AccesoCliente>[]
        : _filtrarAccesos(todos);
    final consultaB = _consultaNorm;
    final sinAccesoFiltrados = _sinAcceso
        .where((c) =>
            _coincideBusqueda(c.nombre, c.telefono, consultaB.q, consultaB.qDig))
        .toList();
    // Lote 1 Argón: seleccionados visibles (misma intersección que
    // usa _generarMasivo): el botón cuenta solo lo que se ve.
    final selVisibles = _seleccion.intersection(
        sinAccesoFiltrados.map((c) => c.clienteId).toSet());

    return Column(
      children: [
        // 1.28 (M4-A14): si lo que se enseña es la foto
        // PERSISTIDA (la red no respondió en esta sesión), la
        // lista lleva su sello honesto con la hora de la
        // última verificación — antes, sin caché en memoria
        // y sin red, la pestaña solo sabía decir «Sin
        // conexión» y no enseñaba nada.
        if (AccesoAppCache.instance.esPersistido &&
            AccesoAppCache.instance.verificadoEn != null)
          Container(
            width: double.infinity,
            color: AppColores.alerta.withValues(alpha: 0.12),
            padding: const EdgeInsets.symmetric(
                horizontal: AppEspacio.lg, vertical: AppEspacio.sm),
            child: Row(
              children: [
                Icon(Icons.wifi_off_rounded,
                    size: 16, color: AppColores.alerta),
                const SizedBox(width: AppEspacio.sm),
                Expanded(
                  child: Text(
                    'Lista guardada · verificada '
                    '${tiempoRelativo(AccesoAppCache.instance.verificadoEn!.toIso8601String())}'
                    ' · sin conexión ahora',
                    style: AppTexto.secundario,
                  ),
                ),
              ],
            ),
          ),
        // v1.4.1 (Pieza 9): estadísticas de adopción y campaña
        // WA. UI136-03: ya no ocupan una fila fija de botones
        // sobre la lista — viven en el menú «Más herramientas»
        // de la fila del buscador (Regla 1: lo ocasional va
        // plegado; el espacio permanente es de la lista).
        // Tarjetas de conteo filtrables (12-15 + Revocados + Sin acceso)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(
              AppEspacio.lg, AppEspacio.md, AppEspacio.lg, AppEspacio.sm),
          child: Row(
            children: [
              _tarjetaFiltro('todos', 'Todos', '${todos.length}',
                  Icons.people_rounded,
                  AppColores.textoSecundario(context)),
              // UI136-09: las tarjetas de conteo en cero no
              // se construyen (regla de Jc); se quedan si son
              // la vista activa, para no dejar al usuario en
              // un filtro sin tarjeta.
              if (activos > 0 || _vista == 'activos')
                _tarjetaFiltro('activos', 'Activos', '$activos',
                    Icons.check_circle_rounded, AppColores.exitoOscuro),
              if (nunca > 0 || _vista == 'nunca')
                _tarjetaFiltro('nunca', 'Nunca han entrado', '$nunca',
                    Icons.login_rounded,
                    AppColores.textoSecundario(context)),
              if (ult7 > 0 || _vista == '7d')
                _tarjetaFiltro('7d', 'Últimos 7 días', '$ult7',
                    Icons.schedule_rounded, AppColores.infoOscuro),
              if (bloqueados > 0 || _vista == 'bloqueados')
                _tarjetaFiltro('bloqueados', 'Bloqueados', '$bloqueados',
                    Icons.lock_rounded, AppColores.alertaOscuro),
              if (revocados > 0 || _vista == 'revocados')
                _tarjetaFiltro('revocados', 'Revocados', '$revocados',
                    Icons.block_rounded,
                    AppColores.textoSecundario(context)),
              // 1.25 T88: si la consulta de sin-acceso
              // FALLO, el contador dice «sin consultar» —
              // nunca un 0 falso (la lista ya lo distingue
              // con _sinAccesoFallo; la tarjeta no).
              if (_sinAccesoFallo ||
                  _sinAcceso.isNotEmpty ||
                  _vista == 'sinacceso')
                _tarjetaFiltro('sinacceso', 'Sin acceso',
                    _sinAccesoFallo
                        ? 'sin consultar'
                        : '${_sinAcceso.length}',
                    Icons.person_add_rounded,
                    AppColores.naranjaOscuro,
                    valorEsTexto: _sinAccesoFallo),
            ],
          ),
        ),
        // Buscador + orden + auditoría
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppEspacio.lg),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _busquedaCtrl,
                  onChanged: (v) => setState(() => _busqueda = v.trim()),
                  decoration: InputDecoration(
                    hintText: 'Buscar por nombre o teléfono…',
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadio.md),
                    ),
                  ),
                ),
              ),
              PopupMenuButton<String>(
                popUpAnimationStyle: estiloAparicionMenuDe(context),
                icon: const Icon(Icons.sort_rounded),
                tooltip: 'Ordenar',
                onSelected: (v) => setState(() => _orden = v),
                itemBuilder: (ctx) => [
                  _itemOrden('ultimo', 'Último acceso'),
                  _itemOrden('nombre', 'Nombre A–Z'),
                  _itemOrden('activacion', 'Fecha de activación'),
                ],
              ),
              IconButton(
                icon: const Icon(Icons.history_rounded),
                tooltip: 'Auditoría del panel',
                onPressed: () => Navigator.of(context).push(
                  RutaIron(
                    builder: (_) => const AuditoriaAccesosScreen(),
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.refresh_rounded),
                tooltip: 'Recargar',
                onPressed: _cargar,
              ),
              // UI136-03: herramientas ocasionales (adopción
              // y campaña) tras el menú, no en fila fija.
              PopupMenuButton<String>(
                popUpAnimationStyle: estiloAparicionMenuDe(context),
                icon: const Icon(Icons.more_horiz_rounded),
                tooltip: 'Más herramientas',
                onSelected: (v) {
                  if (v == 'adopcion') {
                    Navigator.of(context).push(
                      RutaIron(
                        builder: (_) =>
                            const EstadisticasAdopcionScreen(),
                      ),
                    );
                  } else if (v == 'campana') {
                    Navigator.of(context).push(
                      RutaIron(
                        builder: (_) => const CampanaWaScreen(),
                      ),
                    );
                  }
                },
                itemBuilder: (ctx) => const [
                  PopupMenuItem(
                    value: 'adopcion',
                    child: Row(
                      children: [
                        Icon(Icons.bar_chart_rounded, size: 18),
                        SizedBox(width: 8),
                        Text('Adopción'),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'campana',
                    child: Row(
                      children: [
                        Icon(Icons.campaign_rounded, size: 18),
                        SizedBox(width: 8),
                        Text('Campaña WA'),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        // Filtros extra (20-21) + contador (22) + limpiar (23).
        // 1.34 (C-48 · G-06): los dos FilterChip se PLIEGAN en
        // el botón «Filtrar» con el resumen de lo activo; los
        // interruptores viven en la hoja. El contador y el
        // «Limpiar» de la fila se quedan (son información y
        // acción global, no opciones sueltas).
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppEspacio.lg),
          child: Row(
            children: [
              Flexible(child: _botonFiltrosAcceso()),
              const Spacer(),
              // UI136-03: el contador vive en esta fila —
              // antes ocupaba una fila propia sobre la lista.
              Text(
                _vista == 'sinacceso'
                    ? '${sinAccesoFiltrados.length} sin acceso'
                    : '${filtrados.length} accesos',
                style: AppTexto.secundario,
              ),
              if (_hayFiltros)
                TextButton(
                  onPressed: _limpiarFiltros,
                  child: const Text('Limpiar'),
                ),
            ],
          ),
        ),
        const SizedBox(height: AppEspacio.sm),
        Expanded(
          child: _vista == 'sinacceso'
              ? _listaSinAcceso(sinAccesoFiltrados)
              : _listaAccesos(filtrados),
        ),
        if (_vista == 'sinacceso' && _ultimosResultados != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppEspacio.lg, 0, AppEspacio.lg, AppEspacio.sm),
            // 1.36 H-B3 (136-772): las acciones van DEBAJO
            // del texto en un Wrap — como trailing de un
            // ListTile desbordaban a 360 dp con texto
            // grande · UI136-14: Tarjeta de la casa.
            child: Tarjeta(
                color: AppColores.alerta.withValues(alpha: 0.12),
                padding: const EdgeInsets.all(AppEspacio.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.key_rounded, size: 20),
                        SizedBox(width: AppEspacio.sm),
                        Expanded(
                          child: Text('PINs de la última generación',
                              style: AppTexto.cuerpo),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppEspacio.xs),
                    const Text(
                        'Aún no confirmaste la entrega. Si la app se cierra, '
                        'se pierden y habrá que resetearlos.',
                        style: AppTexto.secundario),
                    Wrap(
                      alignment: WrapAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => _mostrarResultadosMasivos(
                              _ultimosResultados!),
                          child: const Text('Ver'),
                        ),
                        TextButton(
                          // F2D-34 (084-14): descartar los
                          // PINs de la última generación pide
                          // confirmación con su consecuencia —
                          // no un toque que los borra en
                          // silencio.
                          onPressed: () async {
                            final ok =
                                await DialogoApp.confirmar(
                              context,
                              titulo: 'Descartar estos PINs',
                              mensaje:
                                  'Si ya entregaste cada PIN a '
                                  'su cliente, se borran de esta '
                                  'pantalla y no se podrán volver '
                                  'a ver.',
                              aceptar: 'Ya los entregué',
                              icono: Icons.delete_sweep_rounded,
                              peligro: true,
                            );
                            if (ok == true && mounted) {
                              setState(
                                  () => _ultimosResultados = null);
                            }
                          },
                          child: const Text('Ya los entregué'),
                        ),
                      ],
                    ),
                  ],
                ),),
          ),
        if (_vista == 'sinacceso' && selVisibles.isNotEmpty)
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(AppEspacio.lg),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // F2D-34 (084-13): el tope se explica
                  // ANTES de tocar, no al chocar con él.
                  const Text(
                    'Se genera un PIN por cliente, hasta 40 '
                    'por lote.',
                    style: AppTexto.secundario,
                  ),
                  const SizedBox(height: AppEspacio.sm),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      icon: const Icon(Icons.group_add_rounded,
                          size: 18),
                      label: Text(_generandoAcceso
                          ? 'Generando…'
                          : selVisibles.length == 1
                              ? 'Generar acceso a 1 seleccionado'
                              : 'Generar acceso a '
                                  '${selVisibles.length} seleccionados'),
                      onPressed:
                          _generandoAcceso ? null : _generarMasivo,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  PopupMenuItem<String> _itemOrden(String valor, String etiqueta) {
    return PopupMenuItem(
      value: valor,
      child: Row(
        children: [
          Icon(_orden == valor ? Icons.check_rounded : null, size: 18),
          const SizedBox(width: 8),
          Text(etiqueta),
        ],
      ),
    );
  }

  /// DES-TU-09 (aprobada por Jc 2026-11-21): el conteo
  /// filtrable es un CHIP compacto de una línea (rótulo ·
  /// cifra, la gramática de los chips de filtro de la
  /// casa), no una tarjeta de 120×~110 dp: la fila de
  /// conteos deja de comerse ~110 dp sobre la lista. El
  /// comportamiento no cambia: tocar filtra, la activa se
  /// tiñe, y el «sin consultar» (1.25 T88) conserva su
  /// tooltip — nunca un 0 falso.
  Widget _tarjetaFiltro(String vista, String etiqueta, String valor,
      IconData icono, Color color,
      {bool valorEsTexto = false}) {
    final seleccionada = _vista == vista;
    final texto = '$etiqueta · $valor';
    final chip = Container(
      // F2D-33 (084-07): los chips de filtro son zona de
      // toque de 48 dp, con el color de su fila.
      constraints: const BoxConstraints(minHeight: 48),
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.md, vertical: AppEspacio.sm),
      decoration: BoxDecoration(
        color: seleccionada
            ? color.withValues(alpha: 0.16)
            : color.withValues(alpha: 0.06),
        border: Border.all(
          color: seleccionada ? color : Colors.transparent,
          width: 1.4,
        ),
        borderRadius: BorderRadius.circular(AppRadio.xl),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icono, color: color, size: 16),
          const SizedBox(width: AppEspacio.xs),
          Text(texto,
              style: AppTexto.cuerpo.copyWith(
                  fontWeight:
                      seleccionada ? FontWeight.w700 : null)),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(right: AppEspacio.sm),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadio.xl),
        onTap: () {
          // Lote 1 Argón: la selección pertenece a la vista sinacceso;
          // al cambiar de tarjeta se limpia para no arrastrar
          // seleccionados invisibles a la generación masiva.
          if (_vista == vista) return;
          setState(() {
            _vista = vista;
            _seleccion.clear();
          });
        },
        child: valorEsTexto
            ? Tooltip(
                message:
                    'La consulta falló: aún no se sabe cuántos son',
                child: chip,
              )
            : chip,
      ),
    );
  }

  Widget _listaAccesos(List<AccesoCliente> lista) {
    if (lista.isEmpty) {
      // 1.30 (Oleada D6, UI130-22): el texto plano pasa
      // al EstadoVacio de la casa, con el escudo de la
      // lámina.
      return const EstadoVacio(
        ilustracion: 'assets/vacio_escudo.webp',
        icono: Icons.shield_rounded,
        titulo: 'Sin resultados con estos filtros.',
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: AppEspacio.lg),
      itemCount: lista.length,
      itemBuilder: (ctx, i) => _filaAcceso(lista[i]),
    );
  }

  /// v1.7.0: distintivo dorado de Cuenta a la Casa en Control de
  /// Acceso (la Casa pasa siempre; se marca, no se bloquea).
  Widget _chipCasa() {
    return Chip(
      label: Text('Casa',
          style: AppTexto.minuscula.copyWith(color: AppColores.casaTexto, fontWeight: FontWeight.w700)),
      avatar: Icon(Icons.home_rounded,
          size: 14, color: AppColores.casaIcono),
      backgroundColor: AppColores.casaFondo,
      visualDensity: VisualDensity.compact,
    );
  }

  Widget _filaAcceso(AccesoCliente a) {
    // (1.36 H-B4 136-882/883) caso explícito para 'activo'
    // y fallback «Estado desconocido»; el chip es el
    // semántico de la casa (contraste verificado, también
    // el de bloqueado).
    final (chipTexto, chipSignificado) = switch (a.estado) {
      'bloqueado' => ('Bloqueado', SignificadoChip.alerta),
      'revocado' => ('Revocado', SignificadoChip.error),
      'activo' => ('Activo', SignificadoChip.exito),
      _ => ('Estado desconocido', SignificadoChip.neutral),
    };
    final ultimo = a.ultimoAccesoEn == null
        ? 'Nunca ha entrado'
        : 'Entró ${tiempoRelativo(a.ultimoAccesoEn!.toIso8601String())}';
    return Tarjeta(padding: EdgeInsets.zero, child: ListTile(
        title: Row(
          children: [
            Flexible(
              child: Text(a.nombre,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                  overflow: TextOverflow.ellipsis),
            ),
            if (_casaIds.contains(a.clienteId)) ...[
              const SizedBox(width: 8),
              _chipCasa(),
            ],
          ],
        ),
        // UI136-08: el chip de estado vive en el subtítulo;
        // el trailing queda solo con botones icono y el
        // nombre gana el ancho (a 1,45× los tres controles
        // lo estrangulaban).
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1.48 F3B-25: persona primero — tras el nombre,
            // lo URGENTE (estado y «PIN sin cambiar») va
            // ANTES de los metadatos, no enterrado al final
            // de su línea.
            Wrap(
              spacing: AppEspacio.xs,
              runSpacing: AppEspacio.xs,
              children: [
                ChipEstado.semantico(
                  texto: chipTexto,
                  significado: chipSignificado,
                ),
                // Cura offline de acceso: el estado que se
                // ve incluye una decisión aún en cola — el
                // chip lo dice, no se disfraza de confirmado.
                if (a.pendienteSync)
                  const ChipEstado.semantico(
                    texto: 'Pendiente de aplicar',
                    significado: SignificadoChip.alerta,
                  ),
                if (a.pinPendiente)
                  ChipEstado.semantico(
                    texto: 'PIN sin cambiar',
                    significado: SignificadoChip.alerta,
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              // F2D-33 (084-10): sin teléfono la línea no
              // empieza por « · » — las partes se unen solo
              // si existen.
              [
                if (a.telefono.isNotEmpty) a.telefono,
                ultimo,
              ].join(' · '),
            ),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (a.estado == 'bloqueado')
              IconButton(
                icon: const Icon(Icons.lock_open_rounded, size: 20),
                // F3B-25: la acción nombra a la persona.
                tooltip: 'Desbloquear a ${a.nombre}',
                onPressed: () => _desbloqueoRapido(a),
              ),
            IconButton(
              icon: const Icon(Icons.more_vert_rounded, size: 20),
              tooltip: 'Opciones de ${a.nombre}',
              onPressed: () => _menuAcciones(a),
            ),
          ],
        ),
        onTap: () => _abrirFicha(a),
      ));
  }

  Future<void> _abrirFicha(AccesoCliente a) async {
    await Navigator.of(context).push(
      RutaIron(
        builder: (_) => FichaAccesoScreen(clienteId: a.clienteId),
      ),
    );
    if (mounted) _cargar();
  }

  /// v1.4.1 (Pieza 2): opciones rápidas sin entrar a la ficha. El
  /// contexto que viaja a las acciones es el de ESTA pantalla (el
  /// State), nunca el de la hoja modal (regla de Argón 2.1); al
  /// terminar cualquier acción se recarga TODO (lista, sin-acceso y
  /// contadores) vía _cargar.
  /// v1.4.1 (panel R2, Sol): exclusión por cliente. Sin ella, con la
  /// Lote 1 Argón: la generación (individual y masiva) no usaba
  /// _conExclusion: un doble toque disparaba dos RPC y el segundo
  /// PIN invalidaba el primero. Una sola bandera para ambas vías
  /// (actúan sobre la misma lista y no pueden solaparse).
  bool _generandoAcceso = false;

  /// F2D-34 (084-12): la generación INDIVIDUAL en curso es
  /// de ESTA fila — el «Generando…» no se pinta en todas.
  /// En la masiva queda null y lo declara el botón masivo.
  int? _generandoClienteId;

  /// conexión lenta el dueño podía confirmar dos acciones rápidas
  /// sobre el mismo acceso (p. ej. dos reseteos de PIN: el segundo
  /// invalida el primero mientras su modal sigue en pantalla). La
  /// ficha ya se protege con su _ocupado; la lista usa este conjunto,
  /// adquirido ANTES de abrir la hoja/confirmación.
  final Set<int> _accionesEnCurso = {};

  Future<void> _conExclusion(
      AccesoCliente a, Future<void> Function() accion) async {
    if (!_accionesEnCurso.add(a.clienteId)) {
      mostrarSnack(context, 'Ya hay una acción en curso para ${a.nombre}.', significado: SignificadoChip.alerta);
      return;
    }
    try {
      await accion();
    } finally {
      _accionesEnCurso.remove(a.clienteId);
    }
  }

  Future<void> _menuAcciones(AccesoCliente a) async {
    if (!AuthService().isOwner) return;
    await _conExclusion(
      a,
      () => mostrarMenuAccionesAcceso(
        context,
        a: a,
        alTerminar: _cargar,
        alAbrirFicha: () => _abrirFicha(a),
      ),
    );
  }

  Future<void> _desbloqueoRapido(AccesoCliente a) async {
    if (!AuthService().isOwner) return;
    await _conExclusion(
      a,
      () => accionSimpleAcceso(
        context,
        clienteId: a.clienteId,
        tipo: 'acceso_desbloquear',
        mensajeOk: '${a.nombre} desbloqueado.',
        alTerminar: _cargar,
        // Argón menos auditados MENOR: el candado desbloqueaba sin
        // confirmación; un toque accidental bastaba.
        confirmarAntes: true,
        titulo: 'Desbloquear acceso',
        texto: '¿Desbloquear el acceso de ${a.nombre}?',
      ),
    );
  }

  Widget _listaSinAcceso(List<_SinAcceso> lista) {
    if (lista.isEmpty) {
      if (_sinAccesoFallo) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(AppEspacio.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.cloud_off_rounded, color: AppColores.error),
                const SizedBox(height: AppEspacio.sm),
                const Text(
                  'No se pudo cargar la lista de clientes sin acceso. '
                  'Revisa la conexión.',
                  textAlign: TextAlign.center,
                  style: AppTexto.secundario,
                ),
                const SizedBox(height: AppEspacio.md),
                OutlinedButton.icon(
                  onPressed: _cargar,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Reintentar'),
                ),
              ],
            ),
          ),
        );
      }
      // 1.39 (nº43 · G6-05 pata b): con búsqueda activa, la
      // lista vacía es «sin coincidencias», no «todos tienen
      // acceso»: el vacío falso felicitaba con clientes sin
      // acceso escondidos por el propio filtro.
      if (_busqueda.isNotEmpty) {
        return const Center(
          child: Text('Sin resultados con estos filtros.',
              style: AppTexto.secundario),
        );
      }
      return const Center(
        child: Text('Todos los clientes tienen acceso. ¡Buen trabajo!',
            style: AppTexto.secundario),
      );
    }
    // Argón menos auditados MEDIO: el tope de 40 es por lote visible.
    // Antes se contaba _seleccion entera y las selecciones ocultas
    // tras buscar bloqueaban el tope antes de llegar a 40 visibles.
    final visiblesIds = lista.map((e) => e.clienteId).toSet();
    // 1.36 H-B3 (136-808): si la última consulta FALLÓ, la
    // lista es la anterior y va SELLADA arriba — antes solo
    // el contador decía «sin consultar» y la lista se
    // pintaba como vigente.
    final sellada = _sinAccesoFallo;
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: AppEspacio.lg),
      itemCount: lista.length + (sellada ? 1 : 0),
      itemBuilder: (ctx, i) {
        if (sellada && i == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: AppEspacio.sm),
            child: Row(
              children: [
                Icon(Icons.unpublished_rounded,
                    size: 18,
                    color: AppColores.alertaTexto(ctx)),
                const SizedBox(width: AppEspacio.xs),
                const Expanded(
                  child: Text(
                    'Lista sin verificar: la última consulta falló; '
                    'esto es lo último que se supo.',
                    style: AppTexto.secundario,
                  ),
                ),
              ],
            ),
          );
        }
        final c = lista[i - (sellada ? 1 : 0)];
        final sel = _seleccion.contains(c.clienteId);
        return Tarjeta(padding: EdgeInsets.zero, child: ListTile(
            // (1.36 H-B4 136-884) la fila entera selecciona.
            onTap: () {
              setState(() {
                if (sel) {
                  _seleccion.remove(c.clienteId);
                } else if (_seleccion
                        .intersection(visiblesIds)
                        .length >=
                    40) {
                  mostrarSnack(context, 'Máximo 40 por lote (límite acordado).', significado: SignificadoChip.alerta);
                } else {
                  _seleccion.add(c.clienteId);
                }
              });
            },
            leading: Checkbox(
              value: sel,
              onChanged: (v) {
                setState(() {
                  if (v == true) {
                    if (_seleccion.intersection(visiblesIds).length >= 40) {
                      mostrarSnack(context, 'Máximo 40 por lote (límite acordado).', significado: SignificadoChip.alerta);
                      return;
                    }
                    _seleccion.add(c.clienteId);
                  } else {
                    _seleccion.remove(c.clienteId);
                  }
                });
              },
            ),
            title: Row(
              children: [
                Flexible(
                  child: Text(c.nombre,
                      style:
                          const TextStyle(fontWeight: FontWeight.w600),
                      overflow: TextOverflow.ellipsis),
                ),
                if (_casaIds.contains(c.clienteId)) ...[
                  const SizedBox(width: 8),
                  _chipCasa(),
                ],
              ],
            ),
            subtitle: Text(
                c.telefono.isNotEmpty ? c.telefono : 'Sin teléfono'),
            trailing: TextButton(
              onPressed:
                  _generandoAcceso ? null : () => _generarPin(c),
              // (1.36 H-B4 136-884) la generación en curso se dice.
              // F2D-34 (084-12): solo en la fila que genera.
              child: Text(_generandoClienteId == c.clienteId
                  ? 'Generando…'
                  : 'Generar PIN'),
            ),
          ));
      },
    );
  }

  Future<void> _generarPin(_SinAcceso cli) async {
    // A10-25·h: la bandera anti-doble-toque se activa
    // ANTES del diálogo de confirmación, no después: con
    // el diálogo abierto, un segundo toque colaba una
    // segunda generación y su PIN invalidaba el primero
    // recién entregado. Se libera al cancelar o al
    // terminar (el finally del cuerpo).
    if (_generandoAcceso) return;
    setState(() {
      _generandoAcceso = true;
      _generandoClienteId = cli.clienteId;
    });
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Generar PIN'),
        content: Text('¿Generar acceso para ${cli.nombre}?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Generar'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) {
      if (mounted) {
        setState(() {
          _generandoAcceso = false;
          _generandoClienteId = null;
        });
      }
      return;
    }
    // Lote 1 Argón: gate propio (la bandera ya la puso la
    // guarda de arriba).
    if (!AuthService().isOwner) {
      if (mounted) {
        setState(() {
          _generandoAcceso = false;
          _generandoClienteId = null;
        });
      }
      return;
    }
    // 1.39 (corr139-g6 nº39 · G6-04 pata a): la mutación
    // invalida la caché ANTES de la RPC: el cargar() posterior
    // no puede unirse a un vuelo anterior a la mutación ni
    // aplicar su foto vieja.
    AccesoAppCache.instance.invalidar();
    // P-GES-06 (1.48, B05-P2): el REGISTRO y lo que viene
    // DESPUÉS (recarga de caché, modal del PIN) son pasos
    // separados: el resultado del registro se captura en una
    // instantánea (pin u omisión) y ningún fallo posterior se
    // presenta como «no se generó». Y un TIMEOUT de la
    // escritura no es un «no»: es «sin confirmar» — se
    // VERIFICA contra la caché de accesos antes de decir
    // nada, porque reintentar a ciegas generaría un segundo
    // PIN que invalida el primero.
    String? pin;
    String? omitido;
    Object? fallo;
    var fueTimeout = false;
    try {
      final res = await Supabase.instance.client
          .rpc(
            'generar_acceso_cliente',
            params: {
              'p_cliente_id': cli.clienteId,
              'p_creado_por': AuthService().username,
            },
          )
          // 1.24 Bloque 4: timeout de escritura (12 s).
          .timeout(const Duration(seconds: 12));
      final data = Map<String, dynamic>.from(res as Map);
      // 1.32 (H-RPC-3/B1-H2): la omisión deliberada del
      // servidor (conversión con vale vivo) se enseña con
      // su `mensaje` como aviso; el cliente NO sale de
      // «sin acceso» ni se finge un PIN generado.
      omitido = mensajeOmitidoGeneracion(data);
      if (omitido == null) {
        pin = '${data['pin_temporal'] ?? ''}';
        if (pin.isEmpty) throw 'El servidor no devolvió el PIN';
      }
    } on TimeoutException {
      fueTimeout = true;
    } catch (e) {
      fallo = e;
    }
    try {
      if (fueTimeout) {
        // Verificación antes de declarar: ¿el acceso existe?
        var confirmado = false;
        try {
          AccesoAppCache.instance.invalidar();
          await AccesoAppCache.instance.cargar();
          confirmado =
              AccesoAppCache.instance.obtener(cli.clienteId) != null;
        } catch (_) {
          // Ni la comprobación respondió: queda sin confirmar.
        }
        if (mounted) {
          if (confirmado) {
            setState(() {
              _sinAcceso
                  .removeWhere((c) => c.clienteId == cli.clienteId);
              _seleccion.remove(cli.clienteId);
            });
            mostrarSnack(context,
                'El acceso de ${cli.nombre} SÍ se generó, pero '
                'el PIN no llegó en la respuesta. Revisa su '
                'ficha de acceso antes de generar otro: un '
                'segundo PIN invalidaría el primero.',
                significado: SignificadoChip.alerta,
                duracion: const Duration(seconds: 8));
          } else {
            mostrarSnack(context,
                'Sin confirmar: no se sabe si el PIN de '
                '${cli.nombre} se generó (la respuesta no '
                'llegó). Revisa la lista antes de reintentar: '
                'un segundo PIN invalidaría el primero.',
                significado: SignificadoChip.alerta,
                duracion: const Duration(seconds: 8));
          }
        }
        return;
      }
      if (fallo != null) {
        if (mounted) {
          mostrarSnack(context, 'Error: ${mensajeErrorAmable(fallo)}',
              significado: SignificadoChip.error);
        }
        return;
      }
      if (omitido != null) {
        if (mounted) {
          mostrarSnack(context, omitido,
              significado: SignificadoChip.alerta,
              duracion: const Duration(seconds: 6));
        }
        return;
      }
      // Éxito con instantánea: la recarga de la caché y el
      // modal van FUERA del try del registro — si la recarga
      // falla, el PIN generado se enseña igual.
      try {
        await AccesoAppCache.instance.cargar();
      } catch (e) {
        AppLog.error('acceso', 'recarga_tras_generar_pin', d: '$e');
      }
      if (mounted) {
        setState(() {
          _sinAcceso.removeWhere((c) => c.clienteId == cli.clienteId);
          _seleccion.remove(cli.clienteId);
        });
        mostrarModalPin(context, pin!, cli.telefono, cli.nombre);
      }
    } finally {
      if (mounted) {
        setState(() {
          _generandoAcceso = false;
          _generandoClienteId = null;
        });
      }
    }
  }

  Future<void> _generarMasivo() async {
    // Lote 1 Argón: solo los seleccionados VISIBLES con el buscador
    // actual. La selección sobrevive al tecleo y al cambio de tarjeta;
    // sin esta intersección se generaban PINs a clientes ocultos.
    final consultaM = _consultaNorm;
    final visibles = _sinAcceso
        .where((c) => _coincideBusqueda(
            c.nombre, c.telefono, consultaM.q, consultaM.qDig))
        .map((c) => c.clienteId)
        .toSet();
    final ids = _seleccion.intersection(visibles).toList();
    if (ids.isEmpty) return;
    // Ajuste Argón (menos auditados M1): el tope 40 por vista no
    // impide acumular más seleccionando con filtros distintos (25
    // con "A" + 25 con "B"); al limpiar el buscador todos son
    // visibles y el lote saldría con 50. Avisar y no enviar:
    // recortar en silencio dejaría clientes creyendo que tienen
    // acceso.
    if (ids.length > 40) {
      if (mounted) {
        mostrarSnack(context, 'Seleccionaste ${ids.length} clientes; el máximo por '
              'lote es 40. Desmarca el excedente y vuelve a generar.',
            significado: SignificadoChip.alerta);
      }
      return;
    }
    // A10-25·h: la bandera se activa ANTES del diálogo,
    // como en _generarPin, y se libera al cancelar.
    if (_generandoAcceso) return;
    setState(() => _generandoAcceso = true);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Generación masiva'),
        content: Text(
          'Se generará acceso para ${ids.length} clientes. '
          'Recibirás la lista de PINs para enviarlos por WhatsApp.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Generar todos'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) {
      if (mounted) setState(() => _generandoAcceso = false);
      return;
    }
    // Lote 1 Argón: gate propio (la bandera ya la puso la
    // guarda de arriba).
    if (!AuthService().isOwner) {
      if (mounted) setState(() => _generandoAcceso = false);
      return;
    }
    // 1.39 (nº39 · G6-04 pata a): invalidar antes de la RPC,
    // como en _generarPin.
    AccesoAppCache.instance.invalidar();
    // P-GES-06 (B05-P2): como en _generarPin — el resultado
    // del registro se captura en una instantánea y la
    // recarga de la caché va FUERA del try: un fallo de la
    // recarga nunca esconde PINs ya generados ni se anuncia
    // como «no se generó». Un timeout es «sin confirmar»:
    // se verifica contra la caché antes de decir nada.
    List<Map<String, dynamic>>? resultados;
    Object? fallo;
    var fueTimeout = false;
    try {
      final res = await Supabase.instance.client
          .rpc(
            'generacion_masiva_accesos',
            params: {'p_cliente_ids': ids},
          )
          // 1.24 Bloque 4: timeout de escritura (12 s).
          .timeout(const Duration(seconds: 12));
      final data = Map<String, dynamic>.from(res as Map);
      resultados = ((data['resultados'] as List?) ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    } on TimeoutException {
      fueTimeout = true;
    } catch (e) {
      fallo = e;
    }
    try {
      if (fueTimeout) {
        var confirmados = 0;
        try {
          AccesoAppCache.instance.invalidar();
          await AccesoAppCache.instance.cargar();
          confirmados = ids
              .where((id) =>
                  AccesoAppCache.instance.obtener(id) != null)
              .length;
        } catch (_) {
          // Ni la comprobación respondió: queda sin confirmar.
        }
        if (mounted) {
          mostrarSnack(context,
              confirmados > 0
                  ? 'Sin confirmar del todo: la respuesta no '
                      'llegó, pero $confirmados de ${ids.length} '
                      'accesos SÍ aparecen generados. Revisa la '
                      'lista antes de reintentar: un segundo PIN '
                      'invalidaría el primero.'
                  : 'Sin confirmar: no se sabe si los PINs se '
                      'generaron (la respuesta no llegó). Revisa '
                      'la lista antes de reintentar.',
              significado: SignificadoChip.alerta,
              duracion: const Duration(seconds: 8));
        }
        return;
      }
      if (fallo != null) {
        if (mounted) {
          mostrarSnack(context, 'Error: ${mensajeErrorAmable(fallo)}',
              significado: SignificadoChip.error);
        }
        return;
      }
      final listaResultados = resultados!;
      // 1.39 (nº42): con la lista de resultados VACÍA no hay
      // diálogo de «PINs generados» que valga: se dice la
      // verdad (el servidor no devolvió a nadie) y la
      // selección queda intacta para reintentar.
      if (listaResultados.isEmpty) {
        if (mounted) {
          mostrarSnack(context,
              'El servidor no devolvió ningún resultado y no se generó ningún PIN. La selección sigue marcada para reintentarlo.',
              significado: SignificadoChip.alerta,
              duracion: const Duration(seconds: 6));
        }
        return;
      }
      try {
        await AccesoAppCache.instance.cargar();
      } catch (e) {
        AppLog.error('acceso', 'recarga_tras_masivo', d: '$e');
      }
      if (mounted) {
        // Auditoría OpenCode 2026-10-20: solo salen de la lista los
        // que el servidor confirmó; los fallidos quedan seleccionados
        // para reintentarlos sin recargar.
        // 1.32 (H-RPC-1): «confirmado» = generado CON PIN
        // (idsGeneradosMasivos): una omisión deliberada del
        // servidor (ok sin PIN) ya no saca al cliente de
        // «sin acceso» — queda en la lista y en la selección,
        // visible para cuando su vale se canjee o caduque.
        final okIds = idsGeneradosMasivos(listaResultados);
        setState(() {
          _sinAcceso.removeWhere((c) => okIds.contains(c.clienteId));
          _seleccion.removeWhere((id) => okIds.contains(id));
          _ultimosResultados = listaResultados;
        });
        _mostrarResultadosMasivos(listaResultados);
      }
    } finally {
      if (mounted) setState(() => _generandoAcceso = false);
    }
  }

  void _mostrarResultadosMasivos(List<Map<String, dynamic>> resultados) {
    showDialog(
      context: context,
      barrierDismissible: false,
      // 1.39 (corr139-g6b · G6-09): el contenido vive en un
      // widget con estado para ganar el ciclo de vida del
      // modal individual: ventana segura mientras los PINs
      // están en claro y limpieza del portapapeles al
      // cerrar por CUALQUIER vía (dispose).
      builder: (ctx) => DialogoResultadosMasivos(
        resultados: resultados,
        alCerrar: () {
          // Confirmación explícita de entrega: los PINs salen de
          // memoria y ya no se pueden reabrir desde el aviso.
          if (mounted) setState(() => _ultimosResultados = null);
        },
      ),
    );
  }
}

/// 1.39 (corr139-g6b · G6-09): diálogo de resultados de la
/// generación masiva con la misma protección que el modal
/// individual de PIN (`modal_pin_acceso.dart`): ventana
/// segura (FLAG_SECURE) mientras hasta 40 PINs están en
/// claro, snack «PIN copiado» al copiar, aviso si WhatsApp
/// no abre y limpieza del portapapeles al cerrar. Antes era
/// un AlertDialog pelado con MENOS protección para 40 PINs
/// que el modal para uno solo.
class DialogoResultadosMasivos extends StatefulWidget {
  final List<Map<String, dynamic>> resultados;
  final VoidCallback alCerrar;

  const DialogoResultadosMasivos({
    super.key,
    required this.resultados,
    required this.alCerrar,
  });

  @override
  State<DialogoResultadosMasivos> createState() =>
      _DialogoResultadosMasivosState();
}

class _DialogoResultadosMasivosState
    extends State<DialogoResultadosMasivos> {
  @override
  void initState() {
    super.initState();
    unawaited(PerfilService.ventanaSegura(true));
  }

  @override
  void dispose() {
    // El dispose corre por TODAS las vías de cierre: la
    // ventana vuelve a ser normal y ningún PIN del lote
    // queda en el portapapeles.
    unawaited(PerfilService.ventanaSegura(false));
    unawaited(
        limpiarPinsDelPortapapeles(pinsGeneradosMasivos(widget.resultados)));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final resultados = widget.resultados;
    // A10-24·h (1.50): el gesto/botón Atrás NO cierra este
    // diálogo: barrierDismissible ya bloqueaba el toque fuera,
    // pero el pop del sistema salía sin pasar por la acción
    // explícita de entrega («Ya los envié»). PopScope con
    // canPop: false hasta esa acción explícita.
    return PopScope(
      canPop: false,
      child: AlertDialog(
        // 1.39 (nº42): ni el título celebra lo que no pasó.
        title: Text(
            resumenResultadosMasivos(resultados).generados > 0
                ? 'PINs generados'
                : 'Resultado de la generación'),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 1.39 (nº42): el encabezado dice el resultado
              // real del lote (generados/omitidos/errores),
              // no un éxito genérico: si no se generó ningún
              // PIN, el texto lo dice y no invita a enviar
              // nada.
              Text(
                resumenResultadosMasivos(resultados).generados > 0
                    ? '${textoResumenMasivo(resultados)}. '
                        'Envía cada PIN a su cliente. Por seguridad '
                        'no se volverán a mostrar.'
                    : '${textoResumenMasivo(resultados)}. '
                        'No se generó ningún PIN en este lote: '
                        'revisa cada caso en la lista.',
                style: AppTexto.secundario,
              ),
              const SizedBox(height: AppEspacio.md),
              // UI136-11: altura acotada y scroll real —
              // el Flexible+shrinkWrap dentro de la Column
              // mínima reventaba con muchos resultados o
              // pantallas bajas.
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: ListView.builder(
                  itemCount: resultados.length,
                  itemBuilder: (ctx, i) {
                    final r = resultados[i];
                    // 1.32 (H-RPC-1): la omisión deliberada se
                    // enseña como lo que es (con su mensaje del
                    // servidor), no como error ni como PIN.
                    if (resultadoMasivoEsOmitido(r)) {
                      return ListTile(
                        dense: true,
                        leading: const Icon(
                            Icons.info_rounded,
                            color: AppColores.naranja,
                            size: 18),
                        title: Text(
                            '${r['nombre'] ?? 'Cliente ${r['cliente_id']}'}'),
                        subtitle: Text('${r['mensaje'] ?? r['motivo'] ?? 'Omitido por el servidor: no se generó PIN.'}'),
                      );
                    }
                    if (!resultadoMasivoEsGenerado(r)) {
                      return ListTile(
                        dense: true,
                        leading: const Icon(Icons.error_outline_rounded,
                            color: AppColores.error, size: 18),
                        title: Text('Cliente ${r['cliente_id']}'),
                        subtitle: Text('${r['error'] ?? 'Error'}'),
                      );
                    }
                    // 1.23 AT-01: misma normalización única
                    // que el modal del PIN (antes el
                    // sanitizador laxo propio + teléfono crudo
                    // en el mensaje).
                    final telWa = normalizarTelefonoWaMe(
                        '${r['telefono'] ?? ''}');
                    // A10-12·h: la MISMA regla de 8 dígitos
                    // del modal individual (telefono8PinAcceso):
                    // aquí el respaldo era el teléfono CRUDO.
                    final tel8 = telefono8PinAcceso(
                        '${r['telefono'] ?? ''}', telWa);
                    return ListTile(
                      dense: true,
                      title: Text('${r['nombre'] ?? ''}'),
                      // F2D-34 (084-16): el PIN es el dato
                      // crítico de la fila — va con peso
                      // propio dentro de la misma gramática
                      // (nombre / PIN · teléfono / acciones).
                      subtitle: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: 'PIN ${r['pin_temporal']}',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: [
                                    FontFeature.tabularFigures()
                                  ]),
                            ),
                            TextSpan(
                                text: ' · ${r['telefono'] ?? ''}'),
                          ],
                        ),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // (1.36 H-B4 136-884) copiar el PIN.
                          // 1.39 (corr139-g6b · G6-09): con el
                          // mismo aviso que el modal individual.
                          IconButton(
                            icon: const Icon(Icons.copy_rounded,
                                size: 20),
                            tooltip: 'Copiar PIN',
                            onPressed: () async {
                              // A10-22·h: esperar la copia antes
                              // de anunciar «PIN copiado» (como
                              // en el modal individual).
                              try {
                                await Clipboard.setData(ClipboardData(
                                    text: '${r['pin_temporal']}'));
                              } catch (_) {
                                if (ctx.mounted) {
                                  mostrarSnack(ctx,
                                      'No se pudo copiar el PIN.',
                                      significado:
                                          SignificadoChip.error);
                                }
                                return;
                              }
                              if (ctx.mounted) {
                                mostrarSnack(ctx, 'PIN copiado');
                              }
                            },
                          ),
                          IconButton(
                        icon: const Icon(Icons.chat_rounded, size: 20),
                        tooltip: 'Enviar por WhatsApp',
                        onPressed: telWa.isEmpty
                            ? null
                            : () async {
                                final mensaje = mensajePinAcceso(
                                    nombre: '${r['nombre']}',
                                    telefono8: tel8,
                                    pin: '${r['pin_temporal']}');
                                // 1.39 (corr139-g6b · G6-09):
                                // el bool de launchUrl se
                                // comprueba, como en el modal
                                // individual: si WhatsApp no
                                // abre, se dice y se ofrece la
                                // alternativa (Copiar PIN).
                                // A10-22·h: una excepción de
                                // launchUrl vale como bool falso.
                                var ok = false;
                                try {
                                  ok = await launchUrl(
                                    Uri.parse(
                                        'https://wa.me/$telWa?text=${Uri.encodeComponent(mensaje)}'),
                                    mode: LaunchMode.externalApplication,
                                  );
                                } catch (_) {}
                                if (!ok && ctx.mounted) {
                                  mostrarSnack(ctx,
                                      'No se pudo abrir WhatsApp. '
                                      'Usa Copiar PIN.',
                                      significado:
                                          SignificadoChip.alerta);
                                }
                              },
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () {
              Navigator.of(context).pop();
              widget.alCerrar();
            },
            child: const Text('Ya los envié (Cerrar)'),
          ),
        ],
      ),
    );
  }
}

// =====================================================================
// Auditoría del panel
// =====================================================================

class AuditoriaAccesosScreen extends StatefulWidget {
  const AuditoriaAccesosScreen({super.key});

  @override
  State<AuditoriaAccesosScreen> createState() =>
      _AuditoriaAccesosScreenState();
}

class _AuditoriaAccesosScreenState extends State<AuditoriaAccesosScreen> {
  bool _cargando = true;
  List<dynamic> _items = [];
  // Yunque R3-M6-4: el fallo de la última carga se pinta
  // como error, nunca como «sin acciones»: pasado el snack
  // transitorio, sin esta bandera la lista vacía por fallo
  // era indistinguible del vacío real.
  bool _falloCarga = false;
  // (1.36 H-B4 136-885) el refresco falló pero hay datos
  // previos en pantalla: banner, no pantalla de error.
  bool _falloRefresco = false;

  static const _nombres = {
    'resetear_pin': 'PIN reseteado',
    'bloquear': 'Bloqueo de acceso',
    'desbloquear': 'Desbloqueo de acceso',
    'revocar': 'Acceso revocado',
    'reactivar': 'Acceso reactivado',
    'forzar_cambio_pin': 'Cambio de PIN forzado',
    'cerrar_sesion': 'Sesión cerrada a distancia',
    'cambiar_telefono': 'Teléfono del acceso cambiado',
    'generar_acceso': 'Acceso generado',
    'generacion_masiva': 'Generación masiva',
    'auto_activacion': 'Auto-activación del cliente',
  };

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    // Lote 1 Argón: sin dueño no se dispara el RPC.
    if (!AuthService().isOwner) return;
    setState(() => _cargando = true);
    try {
      // Autoauditoría 1.22 #2: lectura con timeout (12 s): sin
      // tope, una conexión colgada dejaba el «Cargando…» eterno
      // (un cuelgue no es un error).
      final res = await Supabase.instance.client
          .rpc(
            'listar_auditoria_accesos',
            params: {'p_limite': 100},
          )
          .timeout(const Duration(seconds: 12));
      if (mounted) {
        setState(() {
          _items = (res as List?) ?? [];
          _falloCarga = false;
          _falloRefresco = false;
          _cargando = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          // (1.36 H-B4 136-885) con datos previos el fallo
          // es de REFRESCO: la lista se queda y avisa.
          _falloRefresco = _items.isNotEmpty;
          _falloCarga = _items.isEmpty;
          _cargando = false;
        });
        mostrarSnack(context, 'Error: ${mensajeErrorAmable(e)}', significado: SignificadoChip.error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Lote 1 Argón: pantalla pública; gate propio (el hub no es la
    // única vía posible hasta aquí).
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron( 'Auditoría de accesos'),
        body: const Center(
          child: Text('Solo el dueño puede ver la auditoría.'),
        ),
      );
    }
    return Scaffold(
      appBar: appBarIron(
        'Auditoría de accesos',
        acciones: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            // (1.36 H-B4 136-885) tooltip y ocupado ya van
            // por _cargando (onPressed null mientras carga).
            tooltip: 'Actualizar',
            onPressed: _cargando ? null : _cargar,
          ),
        ],
      ),
      body: _cargando
          // 1.25 T119 (F3-23): texto de carga PROPIO de esta
          // pantalla (antes decía «Cargando control de acceso…»,
          // copiado de la pantalla madre).
          ? const EstadoCargando(texto: 'Cargando auditoría de accesos…')
          : _falloCarga && _items.isEmpty
              // Yunque R3-M6-4: error ≠ vacío.
              ? EstadoError(
                  titulo: 'No se pudo cargar la auditoría',
                  detalle: 'Revisa la conexión e inténtalo de nuevo.',
                  onReintentar: _cargar,
                )
              : _items.isEmpty
              ? const Center(
                  child: Text('Sin acciones registradas todavía.',
                      style: AppTexto.secundario),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_falloRefresco)
                      // (1.36 H-B4 136-885) banner de refresco
                      // fallido sobre los datos previos.
                      Container(
                        width: double.infinity,
                        color: AppColores.alerta.withValues(alpha: 0.12),
                        padding: const EdgeInsets.symmetric(
                            horizontal: AppEspacio.lg,
                            vertical: AppEspacio.sm),
                        child: Text(
                          'No se pudo actualizar: se muestra lo último cargado.',
                          style: AppTexto.secundario.copyWith(
                              color: AppColores.alertaTexto(context)),
                        ),
                      ),
                    // F3-23: la consulta trae como máximo 100 y
                    // la pantalla lo dice: con la lista llena son
                    // los ÚLTIMOS 100, no todo el historial.
                    Padding(
                      padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                          AppEspacio.md, AppEspacio.lg, AppEspacio.xs),
                      child: Text(
                        _items.length >= 100
                            ? 'Últimos 100 movimientos'
                            : _items.length == 1
                                ? '1 movimiento'
                                : '${_items.length} movimientos',
                        style: AppTexto.metadato,
                      ),
                    ),
                    Expanded(
                      child: ListView.builder(
                  itemCount: _items.length,
                  itemBuilder: (ctx, i) {
                    final m = Map<String, dynamic>.from(_items[i] as Map);
                    final cuando = tiempoRelativo(
                        m['creado_en']?.toString());
                    return ListTile(
                      leading: const Icon(Icons.history_rounded, size: 20),
                      title: Text(_nombres['${m['accion']}'] ??
                          '${m['accion']}'),
                      subtitle: Text(
                        [
                          if (m['nombre'] != null) '${m['nombre']}',
                          '${m['actor'] ?? 'sistema'}',
                          cuando,
                        ].join(' · '),
                      ),
                    );
                  },
                      ),
                    ),
                  ],
                ),
    );
  }
}

/// 1.34 (C-48 · G-06): hoja de filtros de Control de acceso:
/// los dos interruptores que antes eran FilterChip
/// permanentes. Copia temporal con Aplicar/Limpiar.
class _HojaFiltrosAcceso extends StatefulWidget {
  final bool pinPendiente;
  final bool inactivos30;

  const _HojaFiltrosAcceso({
    required this.pinPendiente,
    required this.inactivos30,
  });

  @override
  State<_HojaFiltrosAcceso> createState() => _HojaFiltrosAccesoState();
}

class _HojaFiltrosAccesoState extends State<_HojaFiltrosAcceso> {
  late bool _pin = widget.pinPendiente;
  late bool _inactivos = widget.inactivos30;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
            AppEspacio.lg, AppEspacio.md, AppEspacio.lg, AppEspacio.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text('Filtros', style: AppTexto.subtitulo),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  tooltip: 'Cerrar',
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: AppEspacio.sm),
            SwitchListTile(
              value: _pin,
              onChanged: (v) => setState(() => _pin = v),
              title: const Text('PIN sin cambiar'),
              dense: true,
              contentPadding: EdgeInsets.zero,
            ),
            SwitchListTile(
              value: _inactivos,
              onChanged: (v) => setState(() => _inactivos = v),
              title: const Text('Sin entrar +30 días'),
              dense: true,
              contentPadding: EdgeInsets.zero,
            ),
            const SizedBox(height: AppEspacio.lg),
            Row(
              children: [
                TextButton(
                  onPressed: () => setState(() {
                    _pin = false;
                    _inactivos = false;
                  }),
                  child: const Text('Limpiar'),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: () => Navigator.of(context)
                      .pop((pin: _pin, inactivos: _inactivos)),
                  child: const Text('Aplicar'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Yunque 2.34 (F-7): resumen del botón «Filtrar» de Control
/// de acceso con gramática corta. Con los DOS interruptores
/// activos, la forma larga («PIN sin cambiar») no cabía en
/// las 2 líneas de C2-5 a 360 dp × 1.3: el resumen pasa a
/// «PIN + Inactivos +30» (la hoja de filtros conserva los
/// textos completos). Con uno solo, va el texto entero.
/// PURO.
String resumenFiltrosAccesoTxt({
  required bool soloPinPendiente,
  required bool soloInactivos30,
}) {
  if (soloPinPendiente && soloInactivos30) {
    return 'Filtrar · PIN + Inactivos +30';
  }
  final partes = <String>[
    if (soloPinPendiente) 'PIN sin cambiar',
    if (soloInactivos30) 'Inactivos +30',
  ];
  return partes.isEmpty ? 'Filtrar' : 'Filtrar · ${partes.join(' + ')}';
}
