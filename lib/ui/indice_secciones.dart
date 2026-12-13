// lib/ui/indice_secciones.dart
// 1.38 (alcance de secciones): el ÍNDICE COMPLETO de
// las secciones consultables del negocio, tras UNA
// puerta permanente de la principal: «Todas las
// secciones».
//
// Por qué nace: la principal del dueño (Mostrador) no
// tenía ninguna puerta de CONSULTA que no dependiera
// de un conteo pendiente — cada fila de la portada
// existe solo si hay algo que atender (cumpleaños solo
// si alguien cumple HOY, buzón solo si hay partes,
// Zona 1 solo si hubo dinero). El universo consultable
// (el catálogo del Panel clásico, 72 funciones) vivía
// enterrado: Pilar Negocio › App y Reglas › «Panel
// clásico» › módulo › tarjeta (5 toques), o tecleando
// en la Lupa. Jc en campo (2026-11-20): «no tengo
// forma de consultar muchas secciones que antes sí
// podía, como por ejemplo ahora mismo los
// cumpleaños».
//
// La fuente de verdad de los destinos es la de
// siempre: [catalogoFuncionesPanel] (títulos e iconos)
// y el resolvedor único [abrirFuncionLupa] (puertas de
// rol y saltos de pilar incluidos). Aquí solo se
// declara el ORDEN por grupos — el mismo orden en que
// el catálogo agrupa sus funciones — y un test fija
// que cada función del catálogo aparece en el índice
// exactamente una vez: sin huérfanas por construcción.
library;

import 'package:flutter/material.dart';

import '../app_log.dart';
import '../auth.dart';
import '../bloque2_resto.dart' show textoEstadoVentaPlus;
import '../localdb.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'lupa_universal.dart';
import 'panel_buscador.dart';

/// Un grupo del índice: el título que el usuario lee
/// y los ids del catálogo en su orden.
class GrupoIndiceSecciones {
  final String titulo;
  final List<String> ids;

  const GrupoIndiceSecciones(this.titulo, this.ids);
}

/// El índice completo, grupo a grupo. Los grupos y el
/// orden interno replican los del propio catálogo
/// (panel_buscador.dart): la misma palabra en los dos
/// sitios, como manda la casa.
const gruposIndiceSecciones = <GrupoIndiceSecciones>[
  GrupoIndiceSecciones('Caja y dinero', [
    'arqueo',
    'cierre_caja',
    'liquidar',
    'extracto',
    'gastos',
    'historial_caja',
    'pagos_metodo',
    'comparativa',
    'ingresos_periodo',
    'nomina',
    'nomina_precalculada',
    'adelantos',
    'solicitudes_adelanto',
    'congelaciones',
  ]),
  GrupoIndiceSecciones('Clientes e invitados', [
    'usuarios',
    'candado',
    'recuperar',
    'congeladas',
    'papelera',
    'cuentas_casa',
    'vencimientos',
    'comunicacion',
    'cumpleanos',
    'solicitudes_invitados',
    'invitados_frecuentes',
  ]),
  GrupoIndiceSecciones('Comunicación', [
    'plantillas',
    'avisos_entrenadores',
    'avisos_clientes',
    'recordatorios',
    'info_publica',
  ]),
  GrupoIndiceSecciones('Equipo y turnos', [
    'entrenadores_apk',
    'plan_turnos',
    'horario_apertura',
    'permisos',
    'permisos_explicados',
  ]),
  GrupoIndiceSecciones('Tienda', [
    'suplementos',
    'categorias',
    'historial_ventas',
    'fiados',
    'sin_foto',
    'botes',
    'reportes_plus',
    'venta_plus',
    'reservas',
  ]),
  GrupoIndiceSecciones('Contenido', [
    'biblioteca',
    'rutinas_gym',
    'bandeja_gympedia',
  ]),
  GrupoIndiceSecciones('Precios', [
    'precios_metodo',
    'tipos_pago',
    'tarifas',
    'bancarios',
    'pago_base',
  ]),
  GrupoIndiceSecciones('Configuración y sistema', [
    'ajustes_gym',
    'registro_mensual',
    'estado_sync',
    'cola_sync',
    'historial_sync',
    'verificacion_espejo',
    'incidencias',
    'incidencias_sync',
    'premios',
    'comunidad',
    'errores_sync',
    'centro_control',
    'auditoria',
    'auditoria_persona',
    'anomalias',
    'mantenimiento',
    'copia',
    'exportar_csv',
    'exportar_excel',
    'bitacora',
    'bajada',
  ]),
];

/// PURO: los grupos del índice ya resueltos contra el
/// catálogo (título, icono y detalle de cada función).
/// Un id sin entrada en el catálogo se OMITE aquí — el
/// test de completitud es quien grita si eso pasa: el
/// índice y el catálogo no se pueden separar en
/// silencio.
List<({String titulo, List<FuncionPanel> funciones})>
    gruposResueltosIndice() {
  final porId = {for (final f in catalogoFuncionesPanel) f.id: f};
  return [
    for (final g in gruposIndiceSecciones)
      (
        titulo: g.titulo,
        funciones: [
          for (final id in g.ids)
            if (porId[id] != null) porId[id]!,
        ],
      ),
  ];
}

/// La puerta permanente de la principal: una tarjeta
/// sobria al final del Mostrador del dueño, visible
/// siempre (no depende de ningún conteo). El índice
/// es del dueño, como el Panel del que sale el
/// catálogo: la puerta solo se monta con esDueno.
class PuertaTodasSecciones extends StatelessWidget {
  final VoidCallback onTap;

  /// 1.50 B8a-08: toque por fila del mapa — cada grupo del
  /// mapa PARECÍA una entrada individual y no lo era (la
  /// tarjeta entera abría el índice en su cabecera). Si
  /// viene, cada fila abre el índice EN su grupo; sin él,
  /// la puerta se comporta como siempre.
  final ValueChanged<int>? onGrupoTap;

  const PuertaTodasSecciones(
      {super.key, required this.onTap, this.onGrupoTap});

  @override
  Widget build(BuildContext context) {
    // 1.39 (principal nueva, híbrido): la tarjeta de
    // cierre imprime el MAPA de los 8 grupos con su
    // conteo de secciones, derivado de la fuente única
    // [gruposIndiceSecciones]: el mapa que la 1.38 solo
    // nombraba en el subtítulo ahora se ve. Los conteos
    // salen de las listas (nunca un literal): si un grupo
    // gana o pierde una sección, el mapa se corrige solo.
    // F2G-17 (124-07): la puerta cuenta lo RESUELTO, igual
    // que el índice pinta — la misma derivación en los dos
    // sitios, no ids en crudo contra ids resueltos.
    final resueltos = gruposResueltosIndice();
    final total = resueltos.fold<int>(
        0, (suma, g) => suma + g.funciones.length);
    return Tarjeta(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconoModuloBadge.naranja(Icons.grid_view_rounded,
                  tamanoIcono: 26),
              const SizedBox(width: AppEspacio.md),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Todas las secciones',
                        style: AppTexto.subtitulo),
                    SizedBox(height: 2),
                    Text(
                      'Todo el mapa de la app, en un toque.',
                      style: AppTexto.secundario,
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded),
            ],
          ),
          const SizedBox(height: AppEspacio.sm),
          const Divider(height: 1),
          const SizedBox(height: AppEspacio.sm),
          // 1.49 (A7f-04): se renderizan los grupos
          // RESUELTOS, con su conteo directo — antes se
          // iteraban los grupos CRUDOS y se unían por el
          // título con los resueltos: renombrar un grupo
          // en un solo sitio dejaba su conteo a 0 en
          // silencio.
          for (var gi = 0; gi < resueltos.length; gi++)
            InkWell(
              // 1.50 B8a-08: la fila del grupo abre el
              // índice en SU grupo (si el llamador lo da).
              onTap: onGrupoTap == null
                  ? null
                  : () => onGrupoTap!(gi),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(resueltos[gi].titulo,
                          style: AppTexto.secundario,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                    ),
                    Text('${resueltos[gi].funciones.length}',
                        style: AppTexto.secundario.copyWith(
                          fontWeight: FontWeight.w700,
                        )),
                  ],
                ),
              ),
            ),
          const SizedBox(height: AppEspacio.xs),
          Text(
            '$total secciones en total',
            style: AppTexto.metadato,
          ),
        ],
      ),
    );
  }
}

/// DES-PR-06 (aprobada por Jc 2026-11-21): la puerta
/// FINA a «Todas las secciones» — una fila corta sin
/// tarjeta, para el sitio fijo bajo la línea de contexto
/// de la principal. La tarjeta completa
/// ([PuertaTodasSecciones]) se conserva al final del
/// scroll; esta es la puerta que se encuentra sin bajar.
class PuertaTodasSeccionesFina extends StatelessWidget {
  final VoidCallback onTap;

  const PuertaTodasSeccionesFina({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    // F2G-13 (124-05): la puerta fina declara suelo de 48 dp.
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadio.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppEspacio.xs),
        child: Row(
          children: [
            const Icon(Icons.grid_view_rounded,
                size: 20, color: AppColores.naranja),
            const SizedBox(width: AppEspacio.sm),
            Expanded(
              child: Text('Todas las secciones',
                  style: AppTexto.cuerpo
                      .copyWith(fontWeight: FontWeight.w600)),
            ),
            Icon(Icons.chevron_right_rounded,
                size: 20,
                color: AppColores.textoSecundario(context)),
          ],
        ),
      ),
      ),
    );
  }
}

/// La pantalla del índice: los 8 grupos del catálogo
/// con sus funciones, navegables sin teclear nada.
/// Cada fila resuelve por el resolvedor único de la
/// Lupa, SIN cerrar esta pantalla para los destinos de
/// ruta: el destino abre ENCIMA del índice y al volver
/// se está otra vez en el índice (como un índice de
/// verdad). Los saltos de pilar sí cierran el índice:
/// su destino es la cáscara, no una ruta encima.
///
/// ARGON-138 P1-M1: con el cierre al entrar
/// (cerrarActual por defecto), el Future de la ruta del
/// índice — del que cuelga el refresco de Home al
/// volver — completaba al ENTRAR al destino, no al
/// regresar: lo mutado en el destino no recargaba la
/// principal y sus contadores quedaban viejos hasta
/// que la caché de 30 s expirara. Sin cerrar, el
/// refresco de Home corre cuando el índice se cierra
/// de verdad, con todo el trabajo del destino ya
/// hecho. (La estructura de grupos plegados en una
/// tarjeta por grupo es DES-PR-06/07; el contrato
/// cerrarActual: false se conserva en cada fila.)
/// 1.50 A7f-14 (PURO): el detalle de la puerta «Venta
/// Plus» del índice — con la lectura fallida manda el
/// tercer estado «Sin verificar»; sin fallo, el estado
/// vivo (null mientras carga: la fila no pinta detalle).
String? detalleVentaPlusIndice({
  required String? estadoVivo,
  required bool sinVerificar,
}) =>
    sinVerificar ? 'Sin verificar' : estadoVivo;

class IndiceSeccionesScreen extends StatefulWidget {
  /// 1.50 B8a-08: grupo al que bajar al abrir (la fila del
  /// mapa de la puerta «Todas las secciones» abre el
  /// índice EN su grupo, no en la cabecera de siempre).
  final int? grupoInicial;

  const IndiceSeccionesScreen({super.key, this.grupoInicial});

  @override
  State<IndiceSeccionesScreen> createState() =>
      _IndiceSeccionesScreenState();
}

class _IndiceSeccionesScreenState
    extends State<IndiceSeccionesScreen> {
  /// DES-PR-07 (aprobada por Jc 2026-11-21): grupos
  /// plegados por índice; el primero no se pliega nunca
  /// (es la entrada del índice) y todos nacen desplegados
  /// — el pliegue es del lector, no un escondite.
  final Set<int> _plegados = {};

  /// 1.50 B8a-07: el desplazamiento del índice y las
  /// llaves por grupo de la fila de píldoras (el aporte
  /// nuevo de la pieza: saltar a un grupo sin bajar a
  /// mano; el pliegue del grupo 0 no se toca — es
  /// DES-PR-07, decisión aprobada).
  final ScrollController _scrollIndice = ScrollController();
  final Map<int, GlobalKey> _clavesGrupo = {};

  GlobalKey _claveGrupo(int gi) =>
      _clavesGrupo.putIfAbsent(gi, () => GlobalKey());

  /// Baja hasta el grupo [gi] (desplegándolo si estaba
  /// plegado): lo usan las píldoras y el grupo inicial.
  void _irAlGrupo(int gi) {
    if (_plegados.contains(gi)) {
      setState(() => _plegados.remove(gi));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _claveGrupo(gi).currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(ctx,
            duration: const Duration(milliseconds: 300),
            alignment: 0.05);
      }
    });
  }

  // 1.40 (ADJ-SISG-08): estado vivo de la puerta «Venta
  // y métodos del App Plus», leído de los ajustes al
  // abrir (null = aún sin leer: la fila no pinta detalle).
  String? _estadoVentaPlus;

  /// 1.50 A7f-14: tercer estado VISIBLE de la puerta del
  /// Plus — la lectura del estado vivo FALLÓ: la fila dice
  /// «Sin verificar» en vez de quedarse muda como si aún
  /// cargara (el catch anterior tragaba el fallo y el null
  /// era indistinguible de «cargando»).
  bool _ventaPlusSinVerificar = false;

  @override
  void initState() {
    super.initState();
    _cargarEstadoVentaPlus();
    // 1.50 B8a-08: abrir ya bajado en el grupo pedido.
    final gi = widget.grupoInicial;
    if (gi != null) _irAlGrupo(gi);
  }

  @override
  void dispose() {
    _scrollIndice.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 1.50 A7f-14: al reabrir/refrescar el índice se
    // reintenta la lectura que falló.
    if (_ventaPlusSinVerificar) _cargarEstadoVentaPlus();
  }

  Future<void> _cargarEstadoVentaPlus() async {
    try {
      final aj = await LocalDb.instance.getAjustes();
      if (!mounted) return;
      setState(() {
        _estadoVentaPlus = textoEstadoVentaPlus(aj);
        _ventaPlusSinVerificar = false;
      });
    } catch (e) {
      // 1.50 A7f-14: el fallo se NOMBRA (bitácora + tercer
      // estado visible «Sin verificar»), no se traga.
      AppLog.error('ui', 'indice_estado_venta_plus_fallo', d: '$e');
      if (!mounted) return;
      setState(() => _ventaPlusSinVerificar = true);
    }
  }

  /// El detalle que pinta una fila: la puerta del Plus
  /// enseña su estado vivo cuando ya se leyó.
  String? _detalleDe(FuncionPanel f) =>
      // F2G-17 (124-06): mientras el estado vivo no ha llegado
      // la fila no pinta el detalle fijo como si fuera el
      // estado — no pinta detalle hasta tener el vivo.
      f.id == 'venta_plus'
          ? detalleVentaPlusIndice(
              estadoVivo: _estadoVentaPlus,
              sinVerificar: _ventaPlusSinVerificar)
          : f.detalle;

  @override
  Widget build(BuildContext context) {
    // Defensa propia, como el Hub de Comunicación: el
    // catálogo es del Panel del dueño; la pantalla no
    // depende solo de que la puerta monte con esDueno.
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron( 'Todas las secciones'),
        body: const EstadoVacio(
          icono: Icons.lock_rounded,
          titulo: 'Solo el dueño',
          subtitulo: 'El índice de secciones es del dueño.',
        ),
      );
    }
    final grupos = gruposResueltosIndice();
    return Scaffold(
      // 1.50 B8a-04: con su ruta de origen (Mostrador).
      appBar: appBarIron( 'Todas las secciones',
          rutaPadre: 'Mostrador'),
      // 1.49 (A7f-01): la lista es builder por GRUPO —
      // antes ListView(children) construía las ~72 filas
      // de todos los grupos en cada build/pliegue aunque
      // estuvieran fuera de pantalla; ahora cada grupo
      // (cabecera + su tarjeta) se construye al entrar.
      body: ListView.builder(
        controller: _scrollIndice,
        padding: const EdgeInsets.all(AppEspacio.lg),
        itemCount: grupos.length + 1,
        itemBuilder: (context, indice) {
          if (indice == 0) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Todo lo que puedes consultar del negocio, '
                  'en un solo lugar.',
                  style: AppTexto.secundario,
                ),
                // 1.50 B8a-07: la fila de píldoras de grupos
                // — saltar a un grupo sin recorrer el índice
                // entero a mano.
                const SizedBox(height: AppEspacio.sm),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (var gi = 0; gi < grupos.length; gi++) ...[
                        if (gi > 0) const SizedBox(width: AppEspacio.xs),
                        ActionChip(
                          label: Text(grupos[gi].titulo),
                          onPressed: () => _irAlGrupo(gi),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: AppEspacio.sm),
              ],
            );
          }
          final gi = indice - 1;
          return KeyedSubtree(
            key: _claveGrupo(gi),
            child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
            // La cabecera del grupo: en los grupos 2..n es
            // también su pliegue (chevron + toque).
            InkWell(
              onTap: gi == 0
                  ? null
                  : () => setState(() {
                        if (!_plegados.remove(gi)) {
                          _plegados.add(gi);
                        }
                      }),
              child: Row(
                children: [
                  Expanded(
                    child: EncabezadoSeccion(
                        titulo: grupos[gi].titulo.toUpperCase()),
                  ),
                  if (gi > 0)
                    Icon(
                        _plegados.contains(gi)
                            ? Icons.expand_more_rounded
                            : Icons.expand_less_rounded,
                        size: 20,
                        color:
                            AppColores.textoSecundario(context)),
                ],
              ),
            ),
            // DES-PR-07: UNA tarjeta por grupo, con las
            // filas separadas por Divider — fuera las ~72
            // tarjetas sueltas.
            if (!_plegados.contains(gi))
              Tarjeta(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (var fi = 0;
                        fi < grupos[gi].funciones.length;
                        fi++) ...[
                      if (fi > 0)
                        const Divider(
                            height: 1,
                            indent: AppEspacio.lg,
                            endIndent: AppEspacio.lg),
                      InkWell(
                        key: ValueKey(
                            'indice-${grupos[gi].funciones[fi].id}'),
                        onTap: () async {
                          final f = grupos[gi].funciones[fi];
                          await abrirFuncionLupa(context, f.id,
                              cerrarActual: false);
                          // Corrección ronda 3 (Neon,
                          // gestion-tipo-sis): el estado vivo
                          // de la puerta del Plus se relee al
                          // VOLVER de su pantalla (p. ej. de
                          // PreciosMetodoScreen): antes solo
                          // se leía en initState y la fila
                          // quedaba obsoleta tras cambiar un
                          // precio o un interruptor.
                          if (f.id == 'venta_plus') {
                            await _cargarEstadoVentaPlus();
                          }
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(
                              AppEspacio.md),
                          child: Row(
                            children: [
                              IconoModuloBadge.naranja(
                                  grupos[gi].funciones[fi].icono,
                                  tamanoIcono: 26),
                              const SizedBox(
                                  width: AppEspacio.md),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                        grupos[gi]
                                            .funciones[fi]
                                            .titulo,
                                        style:
                                            AppTexto.subtitulo),
                                    if (_detalleDe(grupos[gi]
                                            .funciones[fi]) !=
                                        null) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                          _detalleDe(grupos[gi]
                                              .funciones[fi])!,
                                          style: AppTexto
                                              .secundario),
                                    ],
                                  ],
                                ),
                              ),
                              const Icon(
                                  Icons.chevron_right_rounded),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            const SizedBox(height: AppEspacio.sm),
            ],
            ),
          );
        },
      ),
    );
  }
}
