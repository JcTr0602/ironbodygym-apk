/// 1.25 T100: el buscador del Panel — «¿Qué quieres
/// hacer?». Con la Expansión del Panel, cada función
/// nueva encarece encontrar todas las demás: este es
/// el índice buscable de los destinos del Panel, por
/// nombre y por sinónimo («quitar acceso», «cobrar
/// Plus», «arreglar sync»), con la fila de usados
/// recientemente. La navegación la resuelve admin.dart
/// por id (esta pantalla solo devuelve el id elegido):
/// los destinos que necesitan callbacks del Panel no
/// se duplican aquí.
library;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_log.dart';
import '../auth.dart';
import '../bloque2_resto.dart' show textoEstadoVentaPlus;
import '../cliente_protegido.dart';
import '../localdb.dart';
import 'app_bar.dart';
import 'buscar.dart' show FilaCliente;
import 'componentes.dart';
import 'diseno.dart';
import 'listas.dart' show coincideBusquedaListas;

/// Una función del Panel en el buscador.
class FuncionPanel {
  final String id;
  final String titulo;
  final List<String> sinonimos;
  final IconData icono;

  /// 1.29 (Oleada 5, FB-15): línea bajo el título que
  /// dice DÓNDE se ve el resultado de la función (hoy
  /// solo la usa el anuncio: dónde lo ve el cliente).
  final String? detalle;

  const FuncionPanel({
    required this.id,
    required this.titulo,
    required this.sinonimos,
    required this.icono,
    this.detalle,
  });
}

/// El catálogo: los títulos son los de las tarjetas
/// del Panel (la misma palabra en los dos sitios).
const catalogoFuncionesPanel = <FuncionPanel>[
  // Caja y dinero.
  FuncionPanel(
      id: 'arqueo',
      titulo: 'Arqueo del día',
      sinonimos: ['cuadre', 'contar efectivo', 'caja del día'],
      icono: Icons.fact_check_rounded),
  FuncionPanel(
      id: 'cierre_caja',
      titulo: 'Cierre de caja',
      sinonimos: ['cerrar caja', 'reporte de caja', 'turno sin reporte'],
      icono: Icons.lock_rounded),
  FuncionPanel(
      id: 'liquidar',
      titulo: 'Liquidar efectivo de entrenadores',
      sinonimos: ['pendiente a entregar', 'entrega', 'recoger efectivo'],
      icono: Icons.payments_rounded),
  FuncionPanel(
      id: 'extracto',
      titulo: 'Centro de Compras y Extracto',
      sinonimos: ['extracto', 'compras', 'historial de compras'],
      icono: Icons.receipt_long_rounded),
  FuncionPanel(
      id: 'gastos',
      titulo: 'Últimos gastos',
      sinonimos: ['registrar gasto', 'gastos del día', 'egresos'],
      icono: Icons.money_off_rounded),
  FuncionPanel(
      id: 'historial_caja',
      titulo: 'Historial de caja',
      sinonimos: ['cierres por fecha', 'arqueos viejos'],
      icono: Icons.history_rounded),
  FuncionPanel(
      id: 'pagos_metodo',
      titulo: 'Pagos por método',
      sinonimos: ['efectivo o transferencia', 'métodos de pago'],
      icono: Icons.account_balance_wallet_rounded),
  FuncionPanel(
      id: 'comparativa',
      titulo: 'Comparativa mensual',
      sinonimos: ['mes contra mes', 'ingresos por mes'],
      icono: Icons.bar_chart_rounded),
  FuncionPanel(
      id: 'ingresos_periodo',
      titulo: 'Ingresos por período',
      sinonimos: ['ingresos', 'cuánto entró', 'ventas del período'],
      icono: Icons.trending_up_rounded),
  FuncionPanel(
      id: 'nomina',
      titulo: 'Nómina del mes',
      sinonimos: ['pagar a entrenadores', 'salario', 'nómina'],
      icono: Icons.badge_rounded),
  FuncionPanel(
      id: 'nomina_precalculada',
      titulo: 'Nómina pre-calculada',
      sinonimos: ['previsión de nómina', 'cuánto pagaré'],
      icono: Icons.calculate_rounded),
  FuncionPanel(
      id: 'adelantos',
      titulo: 'Adelantos',
      sinonimos: ['adelanto de salario', 'dar un adelanto'],
      icono: Icons.forward_rounded),
  FuncionPanel(
      id: 'solicitudes_adelanto',
      titulo: 'Solicitudes de adelanto',
      sinonimos: ['aprobar adelanto', 'peticiones de adelanto'],
      icono: Icons.request_quote_rounded),
  FuncionPanel(
      id: 'congelaciones',
      titulo: 'Congelaciones',
      sinonimos: ['congelar mensualidad', 'pausar mensualidad',
        'solicitudes de congelación'],
      icono: Icons.ac_unit_rounded),
  // Clientes e invitados.
  FuncionPanel(
      id: 'usuarios',
      titulo: 'Usuarios',
      sinonimos: ['clientes', 'entrenadores e invitados', 'padrón'],
      icono: Icons.manage_accounts_rounded),
  FuncionPanel(
      id: 'candado',
      titulo: 'Candado de acceso',
      sinonimos: ['quitar acceso', 'bloquear app', 'pausar acceso', 'suspender'],
      icono: Icons.block_rounded),
  FuncionPanel(
      id: 'recuperar',
      titulo: 'Clientes por recuperar',
      sinonimos: ['en riesgo', 'no vienen', 'ausentes', 'recuperación'],
      icono: Icons.person_search_rounded),
  FuncionPanel(
      id: 'congeladas',
      titulo: 'Mensualidades congeladas',
      sinonimos: ['congelar', 'pausadas', 'congelados'],
      icono: Icons.ac_unit_rounded),
  FuncionPanel(
      id: 'papelera',
      titulo: 'Papelera',
      sinonimos: ['eliminados', 'restaurar cliente', 'borrados'],
      icono: Icons.delete_outline_rounded),
  FuncionPanel(
      id: 'cuentas_casa',
      titulo: 'Cuentas a la Casa',
      sinonimos: ['casa', 'no pagan', 'cortesía permanente'],
      icono: Icons.house_rounded),
  FuncionPanel(
      id: 'vencimientos',
      titulo: 'Vencimientos próximos',
      sinonimos: ['a punto de vencer', 'vencen pronto'],
      icono: Icons.event_rounded),
  FuncionPanel(
      id: 'comunicacion',
      titulo: 'Comunicación',
      sinonimos: ['mensajes', 'avisos', 'whatsapp', 'campañas', 'plantillas'],
      icono: Icons.forum_rounded),
  FuncionPanel(
      id: 'cumpleanos',
      titulo: 'Cumpleaños',
      sinonimos: ['cumple', 'felicitar', 'regalo de cumpleaños'],
      icono: Icons.cake_rounded),
  FuncionPanel(
      id: 'solicitudes_invitados',
      titulo: 'Solicitudes de invitados',
      sinonimos: ['quiero inscribirme', 'solicitudes de inscripción'],
      icono: Icons.group_rounded),
  FuncionPanel(
      id: 'invitados_frecuentes',
      titulo: 'Invitados frecuentes',
      sinonimos: ['candidatos a cliente', 'visitas de invitados'],
      icono: Icons.how_to_reg_rounded),
  // Comunicación.
  FuncionPanel(
      id: 'plantillas',
      titulo: 'Plantillas de mensajes',
      sinonimos: ['mensajes guardados', 'textos para whatsapp'],
      icono: Icons.message_rounded),
  FuncionPanel(
      id: 'avisos_entrenadores',
      titulo: 'Avisos para entrenadores',
      sinonimos: ['avisar al staff', 'mensaje a entrenadores'],
      icono: Icons.campaign_rounded),
  // 1.29 (Oleada 5, FB-15): renombrada sin ambigüedad —
  // «avisos» es el CENTRO de avisos (editor de avisos a
  // clientes). 1.30 (§15): la puerta del compositor de
  // anuncios se retiró del Panel; esta es la puerta de
  // avisos que queda.
  FuncionPanel(
      id: 'avisos_clientes',
      titulo: 'Avisos al centro de avisos',
      sinonimos: ['mensaje masivo', 'avisar a clientes', 'avisos'],
      icono: Icons.send_rounded),
  // 1.30 (§15): la entrada «anuncios» se retiró del
  // índice junto con la puerta del Panel (decisión de
  // Jc); la pantalla del compositor queda en el árbol.
  FuncionPanel(
      id: 'recordatorios',
      titulo: 'Recordatorios automáticos',
      sinonimos: ['avisos automáticos', 'recordatorio de vencimiento'],
      icono: Icons.alarm_rounded),
  FuncionPanel(
      id: 'info_publica',
      titulo: 'Información pública',
      sinonimos: ['datos del gym', 'horarios y precios públicos'],
      icono: Icons.info_rounded),
  // Equipo y turnos.
  FuncionPanel(
      id: 'entrenadores_apk',
      titulo: 'Entrenadores y usuarios APK',
      sinonimos: ['crear entrenador', 'cuentas de la app', 'credenciales'],
      icono: Icons.manage_accounts_rounded),
  FuncionPanel(
      id: 'plan_turnos',
      titulo: 'Plan y ajustes de turnos',
      sinonimos: ['patrón semanal', 'horario de turnos', 'excepciones'],
      icono: Icons.calendar_month_rounded),
  FuncionPanel(
      id: 'horario_apertura',
      titulo: 'Horario de apertura',
      sinonimos: ['horario del gym', 'a qué hora abre'],
      icono: Icons.schedule_rounded),
  FuncionPanel(
      id: 'permisos',
      titulo: 'Permisos por entrenador',
      sinonimos: ['qué puede hacer', 'autorizaciones', 'permisos'],
      icono: Icons.admin_panel_settings_rounded),
  FuncionPanel(
      id: 'permisos_explicados',
      titulo: 'Permisos explicados',
      sinonimos: ['qué significa cada permiso', 'ayuda de permisos'],
      icono: Icons.help_outline_rounded),
  // Tienda.
  FuncionPanel(
      id: 'suplementos',
      titulo: 'Catálogo de suplementos',
      sinonimos: ['productos', 'suplementos', 'inventario'],
      icono: Icons.medication_rounded),
  FuncionPanel(
      id: 'categorias',
      titulo: 'Categorías',
      sinonimos: ['categorías de suplementos'],
      icono: Icons.category_rounded),
  FuncionPanel(
      id: 'historial_ventas',
      titulo: 'Historial de ventas',
      sinonimos: ['ventas de suplementos', 'qué se vendió'],
      icono: Icons.point_of_sale_rounded),
  FuncionPanel(
      id: 'fiados',
      titulo: 'Fiados por cobrar',
      sinonimos: ['fiado', 'deudas de clientes', 'por cobrar'],
      icono: Icons.handshake_rounded),
  FuncionPanel(
      id: 'sin_foto',
      titulo: 'Productos sin foto o sin precio',
      sinonimos: ['incompletos', 'sin foto', 'sin precio'],
      icono: Icons.image_not_supported_rounded),
  FuncionPanel(
      id: 'botes',
      titulo: 'Botes y lotes',
      sinonimos: ['pomos', 'servicios', 'dosis', 'abrir bote'],
      icono: Icons.science_rounded),
  FuncionPanel(
      id: 'reportes_plus',
      titulo: 'Reportes App Plus',
      sinonimos: ['cobrar plus', 'confirmar plus', 'pagos del plus'],
      icono: Icons.star_rounded),
  // 1.40 (ADJ-SISG-08): la puerta RESUMIDA de los
  // interruptores del Plus (viven enterrados en Precios
  // por método): el detalle estático lo sustituye en
  // pantalla el estado vivo (textoEstadoVentaPlus)
  // en cuanto la pantalla lo lee de los ajustes.
  FuncionPanel(
      id: 'venta_plus',
      titulo: 'Venta y métodos del App Plus',
      sinonimos: ['vender plus', 'activar venta plus',
        'métodos del plus', 'interruptores plus',
        'precio del plus'],
      icono: Icons.workspace_premium_rounded,
      detalle: 'Venta, métodos y precio del App Plus'),
  FuncionPanel(
      id: 'reservas',
      titulo: 'Reservas',
      sinonimos: ['reservar suplemento', 'apartados'],
      icono: Icons.inventory_2_rounded),
  // Contenido.
  FuncionPanel(
      id: 'biblioteca',
      titulo: 'Biblioteca',
      sinonimos: ['gympedia', 'artículos', 'guía de clientes'],
      icono: Icons.menu_book_rounded),
  FuncionPanel(
      id: 'rutinas_gym',
      titulo: 'Rutinas del gym',
      sinonimos: ['banco de rutinas', 'rutinas para clientes'],
      icono: Icons.fitness_center_rounded),
  FuncionPanel(
      id: 'bandeja_gympedia',
      titulo: 'Bandeja GymPedia',
      sinonimos: ['solicitudes de artículos', 'borradores gympedia'],
      icono: Icons.inbox_rounded),
  // Precios (el centro de T99).
  FuncionPanel(
      id: 'precios_metodo',
      titulo: 'Precios por método',
      sinonimos: ['precios', 'mensualidad', 'cuánto cuesta', 'tarifas'],
      icono: Icons.tune_rounded),
  FuncionPanel(
      id: 'tipos_pago',
      titulo: 'Tipos de pago',
      sinonimos: ['períodos', 'semanal quincenal', 'ofertas'],
      icono: Icons.payments_rounded),
  FuncionPanel(
      id: 'tarifas',
      titulo: 'Tarifas especiales',
      sinonimos: ['precio especial', 'descuento de un cliente'],
      icono: Icons.local_offer_rounded),
  FuncionPanel(
      id: 'bancarios',
      titulo: 'Datos bancarios',
      sinonimos: ['tarjetas', 'bandec', 'bpa', 'móvil de confirmación'],
      icono: Icons.account_balance_rounded),
  FuncionPanel(
      id: 'pago_base',
      titulo: 'Pago base a entrenadores',
      sinonimos: ['cuánto por cliente', 'pago por cliente pagado'],
      icono: Icons.payments_rounded),
  // Configuración y sistema.
  FuncionPanel(
      id: 'ajustes_gym',
      titulo: 'Ajustes del gym',
      sinonimos: ['configuración', 'métodos y textos'],
      icono: Icons.settings_rounded),
  FuncionPanel(
      id: 'registro_mensual',
      titulo: 'Registro mensual',
      sinonimos: ['resumen del mes', 'copiar registro'],
      icono: Icons.book_rounded),
  FuncionPanel(
      id: 'estado_sync',
      titulo: 'Estado de sync',
      sinonimos: ['arreglar sync', 'sincronización', 'diagnóstico'],
      icono: Icons.sync_rounded),
  FuncionPanel(
      id: 'cola_sync',
      titulo: 'Cola de sincronización',
      sinonimos: ['operaciones pendientes', 'reintentar subida'],
      icono: Icons.queue_rounded),
  FuncionPanel(
      id: 'historial_sync',
      titulo: 'Historial de sync',
      sinonimos: ['eventos de sincronización'],
      icono: Icons.history_rounded),
  FuncionPanel(
      id: 'verificacion_espejo',
      titulo: 'Verificación del espejo',
      sinonimos: ['espejo desfasado', 'comprobar datos'],
      icono: Icons.fact_check_rounded),
  // 1.29 (Oleada 5, D-23): el mismo renombre que la
  // tarjeta del módulo Control — esta entrada abre los
  // REPORTES (v1.3.0), no las incidencias de sync; sus
  // sinónimos viejos describían las de sync y llevaban
  // a la puerta equivocada. Las de sync ganan su
  // entrada propia, debajo.
  FuncionPanel(
      id: 'incidencias',
      titulo: 'Incidencias (reportes)',
      sinonimos: ['reportes de clientes', 'reportes del equipo'],
      icono: Icons.warning_amber_rounded),
  FuncionPanel(
      id: 'incidencias_sync',
      titulo: 'Incidencias de sync',
      sinonimos: ['operaciones rechazadas', 'revisar sync', 'errores por aprobar'],
      icono: Icons.sync_problem_rounded),
  FuncionPanel(
      id: 'premios',
      titulo: 'Premios por aprobar',
      sinonimos: ['vales', 'logros de clientes', 'canjear premio', 'constancia real'],
      icono: Icons.emoji_events_rounded),
  // H-07 (Argón 1.27): la tarjeta «Comunidad» del
  // Panel no estaba en el índice del buscador: sin
  // esta entrada (y su case en _abrirFuncionPanel)
  // el destino era inalcanzable desde la búsqueda.
  FuncionPanel(
      id: 'comunidad',
      titulo: 'Comunidad',
      sinonimos: ['perfiles visibles', 'social', 'ocultar perfil de cliente'],
      icono: Icons.groups_rounded),
  FuncionPanel(
      id: 'errores_sync',
      titulo: 'Errores de sync',
      sinonimos: ['fallos de sincronización'],
      icono: Icons.error_outline_rounded),
  FuncionPanel(
      id: 'centro_control',
      titulo: 'Centro de control',
      sinonimos: ['auditoría', 'qué pasó', 'registro', 'anomalías', 'por persona'],
      icono: Icons.fact_check_rounded),
  FuncionPanel(
      id: 'auditoria',
      titulo: 'Auditoría',
      sinonimos: ['quién hizo qué', 'historial de cambios'],
      icono: Icons.manage_search_rounded),
  FuncionPanel(
      id: 'auditoria_persona',
      titulo: 'Auditoría por persona',
      sinonimos: ['actividad de una persona', 'qué hizo'],
      icono: Icons.person_search_rounded),
  FuncionPanel(
      id: 'anomalias',
      titulo: 'Anomalías',
      sinonimos: ['detección silenciosa', 'cosas raras'],
      icono: Icons.radar_rounded),
  FuncionPanel(
      id: 'mantenimiento',
      titulo: 'Mantenimiento',
      sinonimos: ['limpieza', 'herramientas del sistema'],
      icono: Icons.build_rounded),
  FuncionPanel(
      id: 'copia',
      titulo: 'Copia de seguridad',
      sinonimos: ['respaldo', 'exportar la base', 'backup'],
      icono: Icons.backup_rounded),
  FuncionPanel(
      id: 'exportar_csv',
      titulo: 'Exportar CSV',
      sinonimos: ['exportar clientes', 'csv del mes'],
      icono: Icons.table_chart_rounded),
  FuncionPanel(
      id: 'exportar_excel',
      titulo: 'Exportar Excel',
      sinonimos: ['exportar a excel', 'hoja de cálculo'],
      icono: Icons.grid_on_rounded),
  FuncionPanel(
      id: 'bitacora',
      titulo: 'Bitácora',
      sinonimos: ['registro de diagnóstico', 'log'],
      icono: Icons.bug_report_rounded),
  FuncionPanel(
      id: 'bajada',
      titulo: 'Bajada completa',
      sinonimos: ['redescargar todo', 'resincronizar espejos'],
      icono: Icons.download_for_offline_rounded),
];

/// PURO: normaliza para buscar — minúsculas, sin
/// acentos ni eñe, espacios colapsados.
String normalizarTextoPanel(String s) {
  const mapa = {
    'á': 'a', 'é': 'e', 'í': 'i', 'ó': 'o', 'ú': 'u', 'ü': 'u',
    'ñ': 'n',
  };
  final buf = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    buf.write(mapa[ch] ?? ch);
  }
  return buf.toString().replaceAll(_reEspaciosPanel, ' ').trim();
}

/// A10-01·m: los RegExp de normalización/búsqueda se
/// compilan una vez (antes nacían en cada llamada y, los
/// de dígitos, en cada cliente de cada tecla).
final RegExp _reEspaciosPanel = RegExp(r'\s+');
final RegExp _reNoDigitoPanel = RegExp(r'\D');
final RegExp _reSoloDigitosPanel = RegExp(r'[\d\s-]');

/// A10-01·m: el texto buscable de cada función del
/// catálogo, normalizado una vez (el catálogo es
/// constante; antes se re-normalizaba entero por tecla).
final Map<String, String> _textoBuscableFuncion = {
  for (final f in catalogoFuncionesPanel)
    f.id: normalizarTextoPanel('${f.titulo} ${f.sinonimos.join(' ')}'),
};

/// PURO: las funciones cuya título+sinónimos contienen
/// TODOS los tokens de la consulta (busca por palabras
/// sueltas, en cualquier orden). Consulta vacía → nada
/// (la pantalla enseña los recientes en ese caso).
List<FuncionPanel> buscarFuncionesPanel(String consulta,
    {List<FuncionPanel> catalogo = catalogoFuncionesPanel}) {
  final q = normalizarTextoPanel(consulta);
  if (q.isEmpty) return const [];
  final tokens = q.split(' ');
  return [
    for (final f in catalogo)
      if (tokens.every((t) => (_textoBuscableFuncion[f.id] ??
              normalizarTextoPanel(
                  '${f.titulo} ${f.sinonimos.join(' ')}'))
          .contains(t)))
        f,
  ];
}

/// PURO (1.25 Panel 11): clientes del espejo que casan
/// con la consulta — TODOS los tokens dentro de
/// nombre+teléfono, con la misma normalización de las
/// funciones. Una consulta de un solo carácter no busca
/// personas (sería ruido). Fuera eliminados y filas
/// optimistas (id <= 0); tope [limite].
List<Map<String, dynamic>> buscarClientesPanel(
  String consulta,
  List<Map<String, dynamic>> clientes, {
  int limite = 8,
}) {
  final q = normalizarTextoPanel(consulta);
  if (q.length < 2) return const [];
  final tokens = q.split(' ');
  final out = <Map<String, dynamic>>[];
  for (final c in clientes) {
    final id = (c['id'] as num?)?.toInt() ?? 0;
    if (id <= 0 || LocalDb.esEliminadoDe(c)) continue;
    // Argón 1.25 ALTA: un cliente protegido jamás sale
    // en el buscador para un no-dueño (la vista
    // protegida es el filtro canónico del proyecto;
    // para el dueño devuelve false y ve todo).
    if (esVistaProtegida(c)) continue;
    final texto = normalizarTextoPanel(
        '${c['nombre'] ?? ''} ${c['telefono'] ?? ''} ${c['movil'] ?? ''}');
    // 1.36 H-C1 (136-582): como la búsqueda principal —
    // si la consulta ENTERA son dígitos (con espacios o
    // guiones tecleados), se compara unida contra los
    // DÍGITOS del teléfono, con el prefijo 53 resuelto
    // por sufijo en ambos sentidos.
    // Yunque 1.36 exhaustivo (EB-01): el panel solo miraba
    // `telefono` y un cliente migrado no se encontraba por
    // su `movil`. Los dígitos se comparan POR CAMPO (nunca
    // unidos: un match a caballo entre los dos números
    // sería un falso positivo, lección de 136-16).
    final telsDigitos = <String>[
      '${c['telefono'] ?? ''}'.replaceAll(_reNoDigitoPanel, ''),
      '${c['movil'] ?? ''}'.replaceAll(_reNoDigitoPanel, ''),
    ];
    final qDigitos = q.replaceAll(_reNoDigitoPanel, '');
    final esConsultaTelefono = qDigitos.length >= 4 &&
        q.replaceAll(_reSoloDigitosPanel, '').isEmpty;
    if (esConsultaTelefono) {
      final casa = telsDigitos.any((td) =>
          td.isNotEmpty &&
          (td.endsWith(qDigitos) ||
              qDigitos.endsWith(td) ||
              td.contains(qDigitos)));
      if (casa) {
        out.add(c);
        if (out.length >= limite) break;
      }
      continue;
    }
    // 1.50 (B4a-03): el núcleo de coincidencia es el
    // COMÚN de Listas (tokens sin tildes sobre el nombre +
    // dígitos del teléfono efectivo/carnet); los extras de
    // esta superficie (texto con movil, puertas de rol y de
    // eliminado, tope) se conservan como alternativa.
    if (tokens.every((t) => texto.contains(t)) ||
        coincideBusquedaListas(c, consulta)) {
      out.add(c);
      if (out.length >= limite) break;
    }
  }
  return out;
}

/// PURO: los recientes como funciones del catálogo, en
/// el orden guardado (más reciente primero), sin ids
/// que ya no existan.
List<FuncionPanel> recientesPanel(List<String> ids,
    {List<FuncionPanel> catalogo = catalogoFuncionesPanel}) {
  final porId = {for (final f in catalogo) f.id: f};
  return [
    for (final id in ids)
      if (porId[id] != null) porId[id]!,
  ];
}

const _kRecientesPanel = 'panel_buscador_recientes_v1';

/// 1.36 H-B2 (136-580): ¿la consulta parece un NOMBRE o un
/// TELÉFONO (y no una función)? 4+ dígitos seguidos, o dos o
/// más palabras de letras. PURO. Cuando lo parece, los
/// clientes mandan y las funciones se limitan.
bool consultaPareceNombreOTelefono(String q) {
  final t = q.trim();
  if (t.isEmpty) return false;
  final digitos = t.replaceAll(RegExp(r'[^0-9]'), '');
  if (digitos.length >= 4 && digitos.length >= t.length - 1) {
    return true;
  }
  final palabras =
      t.split(RegExp(r'\s+')).where((w) => w.length >= 2).toList();
  return palabras.length >= 2 &&
      palabras.every((w) => RegExp(r'^[^0-9]+$').hasMatch(w));
}
const _kMaxRecientesPanel = 5;

/// La pantalla del buscador: devuelve el id elegido
/// con Navigator.pop (o null al salir sin elegir).
class BuscadorPanelScreen extends StatefulWidget {
  const BuscadorPanelScreen({super.key});

  @override
  State<BuscadorPanelScreen> createState() =>
      _BuscadorPanelScreenState();
}

class _BuscadorPanelScreenState extends State<BuscadorPanelScreen> {
  final _ctrl = TextEditingController();
  final _foco = FocusNode();
  var _consulta = '';
  List<String> _recientesIds = [];
  // 1.25 Panel 11: el espejo de clientes para la mitad
  // «clientes» del buscador global. Se pinta sin él y se
  // rellena al llegar (es local: no hay red de por medio).
  List<Map<String, dynamic>> _clientes = const [];
  // 1.36 H-B2 (136-576): la carga del espejo tiene estado:
  // «Nada con ese nombre» solo se afirma tras cargar bien.
  bool _cargandoClientes = true;
  bool _errorClientes = false;
  // 1.40 (ADJ-SISG-08): estado vivo de la puerta «Venta
  // y métodos del App Plus» (null = aún sin leer; la
  // fila enseña entonces su detalle estático).
  String? _estadoVentaPlus;

  // Argón 1.25 ALTA (segunda capa): el buscador global
  // es del Panel (territorio del dueño); un no-dueño ni
  // siquiera carga el espejo de clientes.
  bool get _soyDueno => AuthService().isOwner;

  @override
  void initState() {
    super.initState();
    _cargarRecientes();
    if (_soyDueno) {
      _cargarClientes();
      _cargarEstadoVentaPlus();
    }
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _foco.requestFocus());
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _foco.dispose();
    super.dispose();
  }

  /// ADJ-SISG-08: lee los ajustes UNA vez y resume el
  /// estado de la venta del Plus para la puerta. Si la
  /// lectura falla, la fila se queda con su detalle
  /// estático (la puerta nunca miente un estado).
  Future<void> _cargarEstadoVentaPlus() async {
    try {
      final aj = await LocalDb.instance.getAjustes();
      if (!mounted) return;
      setState(() => _estadoVentaPlus = textoEstadoVentaPlus(aj));
    } catch (_) {
      // Sin estado: detalle estático.
    }
  }

  Future<void> _cargarRecientes() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() =>
        _recientesIds = prefs.getStringList(_kRecientesPanel) ?? []);
  }

  Future<void> _cargarClientes() async {
    try {
      final filas = await LocalDb.instance.allMirror('clientes');
      if (!mounted) return;
      setState(() {
        _clientes = filas;
        _cargandoClientes = false;
        _errorClientes = false;
      });
    } catch (e) {
      // Sin espejo legible, el buscador de funciones sigue —
      // Y ESPECIFICADO: pero desde el Yunque de App 1.31
      // (C1-6) el fallo queda en bitácora, no en silencio.
      AppLog.aviso('panel_buscador', 'clientes_fallo', d: '$e');
      if (mounted) {
        setState(() {
          _cargandoClientes = false;
          _errorClientes = true;
        });
      }
    }
  }

  // 1.36 H-B2 (136-581): borrado de recientes del panel.
  Future<void> _borrarRecientePanel(String id) async {
    setState(() =>
        _recientesIds = _recientesIds.where((r) => r != id).toList());
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kRecientesPanel, _recientesIds);
  }

  Future<void> _borrarRecientesPanel() async {
    // F2E-28: borrar recientes se puede deshacer.
    final previos = List<String>.from(_recientesIds);
    setState(() => _recientesIds = []);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kRecientesPanel);
    if (!mounted) return;
    mostrarSnack(context, 'Recientes borrados.',
        accion: 'Deshacer',
        alAccion: () async {
          setState(() => _recientesIds = previos);
          await prefs.setStringList(_kRecientesPanel, previos);
        });
  }

  void _elegirCliente(Map<String, dynamic> c) =>
      Navigator.pop(context, 'cliente:${c['id']}');

  Widget _filaCliente(Map<String, dynamic> c) {
    // 1.36 H-B2 (136-577): la MISMA fila de cliente que la
    // lupa y Buscar (FilaCliente), no un ListTile propio.
    // La auditoría de avatares 1.36 pedía aquí la miniatura
    // con foto (la fila se quedaba en iniciales): FilaCliente
    // ya pinta la foto cuando existe (AvatarCliente con el
    // File resuelto) y la inicial solo como respaldo, así
    // que la forma del principal cumple las dos intenciones.
    return FilaCliente(
      cliente: c,
      desambiguar: !esVistaProtegida(c),
      onTap: () => _elegirCliente(c),
    );
  }

  Future<void> _elegir(FuncionPanel f) async {
    final prefs = await SharedPreferences.getInstance();
    final nuevos = [
      f.id,
      ..._recientesIds.where((id) => id != f.id),
    ].take(_kMaxRecientesPanel).toList();
    await prefs.setStringList(_kRecientesPanel, nuevos);
    if (!mounted) return;
    Navigator.pop(context, f.id);
  }

  Widget _fila(FuncionPanel f, {bool esReciente = false}) =>
      ListTile(
        leading: Icon(f.icono, color: AppColores.naranja),
        title: Text(f.titulo),
        // ADJ-SISG-08: la puerta del Plus enseña su
        // estado vivo cuando ya se leyó.
        subtitle: (f.id == 'venta_plus' && _estadoVentaPlus != null)
            ? Text(_estadoVentaPlus!)
            : f.detalle == null
                ? null
                : Text(f.detalle!),
        // 136-581: en recientes, la X borra; fuera, el chevron.
        trailing: esReciente
            ? IconButton(
                icon: const Icon(Icons.close_rounded, size: 18),
                tooltip: 'Quitar de recientes',
                onPressed: () => _borrarRecientePanel(f.id),
              )
            : const Icon(Icons.chevron_right_rounded),
        onTap: () => _elegir(f),
      );


  /// A10-07·m: envuelve los ítems (como constructores
  /// perezosos) en un ListView.builder: antes cada lista
  /// del buscador construía todas sus filas en cada build.
  Widget _listaPerezosa(Key key, List<Widget Function()> items) {
    return ListView.builder(
      key: key,
      itemCount: items.length,
      itemBuilder: (context, i) => items[i](),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_soyDueno) {
      return Scaffold(
        appBar: appBarIron( 'Buscar en el Panel'),
        // 136-577: vacío con candado de la casa, no texto suelto.
        body: const EstadoVacio(
          icono: Icons.lock_rounded,
          titulo: 'Solo el dueño usa el buscador',
          subtitulo: 'El buscador del Panel es territorio del dueño.',
        ),
      );
    }
    // 136-580: si la consulta parece nombre/teléfono, las
    // funciones se limitan a 3 y los clientes van primero.
    final parecePersona = consultaPareceNombreOTelefono(_consulta);
    final resultadosTodos = buscarFuncionesPanel(_consulta);
    final resultados =
        parecePersona ? resultadosTodos.take(3).toList() : resultadosTodos;
    final clientesRes = buscarClientesPanel(_consulta, _clientes);
    final recientes = recientesPanel(_recientesIds);
    return Scaffold(
      appBar: appBarIron( 'Buscar en el Panel'),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(AppEspacio.lg),
            child: CampoTexto(
              controller: _ctrl,
              hint: '¿Qué quieres hacer?',
              icono: Icons.search_rounded,
              focusNode: _foco,
              accionTexto: TextInputAction.search,
              onSubmitted: (_) => _foco.unfocus(),
              onChanged: (v) => setState(() => _consulta = v),
            ),
          ),
          Expanded(
            // 136-578: cruce por modo con clave.
            child: AnimatedSwitcher(
              duration:
                  AppMovimiento.resuelta(context, AppMovimiento.corta),
              child: _consulta.trim().isEmpty
                  ? _listaPerezosa(const ValueKey('panel-catalogo'), [
                      if (recientes.isNotEmpty) ...[
                        // 136-577: encabezado de sección de la
                        // casa; 136-581: con «Borrar recientes».
                        () => EncabezadoSeccion(
                              titulo: 'USADOS RECIENTEMENTE',
                              accionTexto: 'Borrar recientes',
                              onAccion: _borrarRecientesPanel,
                            ),
                        for (final f in recientes)
                          () => _fila(f, esReciente: true),
                        () => const Divider(),
                      ],
                      () => const EncabezadoSeccion(
                          titulo: 'TODAS LAS FUNCIONES'),
                      // F2E-28: lo ya mostrado en Recientes no
                      // se repite en el catálogo completo.
                      for (final f in catalogoFuncionesPanel)
                        if (!_recientesIds.contains(f.id))
                          () => _fila(f),
                    ])
                  : _cargandoClientes &&
                          resultados.isEmpty &&
                          clientesRes.isEmpty
                      ? const EstadoCargando(
                          key: ValueKey('panel-cargando'),
                          texto: 'Cargando clientes…')
                      : _errorClientes &&
                              resultadosTodos.isEmpty &&
                              clientesRes.isEmpty
                          ? EstadoError(
                              key: const ValueKey('panel-error'),
                              titulo:
                                  'No se pudo leer el espejo de clientes',
                              detalle: 'Las funciones tampoco '
                                  'respondieron a ese nombre.',
                              onReintentar: _cargarClientes,
                            )
                          : _errorClientes
                              ? _listaPerezosa(
                                  const ValueKey('panel-resultados'), [
                                  () => EstadoError(
                                        titulo: 'No se pudo leer '
                                            'el espejo de clientes',
                                        detalle: 'Los clientes no '
                                            'se pueden buscar ahora; '
                                            'las funciones sí.',
                                        onReintentar: () {
                                          setState(() =>
                                              _cargandoClientes =
                                                  true);
                                          _cargarClientes();
                                        },
                                      ),
                                  if (resultados.isNotEmpty) ...[
                                    () => const EncabezadoSeccion(
                                        titulo: 'FUNCIONES'),
                                    for (final f in resultados)
                                      () => _fila(f),
                                  ],
                                ])
                              : (resultados.isEmpty && clientesRes.isEmpty)
                              ? const EstadoVacio(
                                  key: ValueKey('panel-vacio'),
                                  icono: Icons.search_off_rounded,
                                  // 136-576: solo tras cargar bien.
                                  titulo: 'Nada con ese nombre',
                                  subtitulo: 'Prueba con «sync», '
                                      '«precios» o «acceso».',
                                )
                              : _listaPerezosa(
                                  const ValueKey('panel-resultados'), [
                                    if (parecePersona &&
                                        clientesRes.isNotEmpty) ...[
                                      () => const EncabezadoSeccion(
                                          titulo: 'CLIENTES'),
                                      for (final c in clientesRes)
                                        () => _filaCliente(c),
                                      if (resultados.isNotEmpty)
                                        () => const Divider(),
                                    ],
                                    if (resultados.isNotEmpty) ...[
                                      () => const EncabezadoSeccion(
                                          titulo: 'FUNCIONES'),
                                      for (final f in resultados)
                                        () => _fila(f),
                                      if (parecePersona &&
                                          resultadosTodos.length >
                                              resultados.length)
                                        () => Padding(
                                          padding: const EdgeInsets
                                              .symmetric(
                                              horizontal:
                                                  AppEspacio.lg,
                                              vertical: AppEspacio.sm),
                                          child: Text(
                                            'Y ${resultadosTodos.length - resultados.length} '
                                            'funciones más con ese texto: '
                                            'sigue escribiendo para '
                                            'afinar.',
                                            style:
                                                AppTexto.secundario,
                                          ),
                                        ),
                                    ],
                                    if (!parecePersona &&
                                        clientesRes.isNotEmpty) ...[
                                      if (resultados.isNotEmpty)
                                        () => const Divider(),
                                      () => const EncabezadoSeccion(
                                          titulo: 'CLIENTES'),
                                      for (final c in clientesRes)
                                        () => _filaCliente(c),
                                    ],
                                ]),
            ),
          ),
        ],
      ),
    );
  }
}
