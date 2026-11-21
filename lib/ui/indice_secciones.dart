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

import '../auth.dart';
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

  const PuertaTodasSecciones({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Tarjeta(
      onTap: onTap,
      child: Row(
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
                  'El índice completo: caja, clientes, '
                  'comunicación, equipo, tienda, precios '
                  'y sistema',
                  style: AppTexto.secundario,
                ),
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded),
        ],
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
/// hecho.
class IndiceSeccionesScreen extends StatelessWidget {
  const IndiceSeccionesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    // Defensa propia, como el Hub de Comunicación: el
    // catálogo es del Panel del dueño; la pantalla no
    // depende solo de que la puerta monte con esDueno.
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron(context, 'Todas las secciones'),
        body: const EstadoVacio(
          icono: Icons.lock_rounded,
          titulo: 'Solo el dueño',
          subtitulo: 'El índice de secciones es del dueño.',
        ),
      );
    }
    final grupos = gruposResueltosIndice();
    return Scaffold(
      appBar: appBarIron(context, 'Todas las secciones'),
      body: ListView(
        padding: const EdgeInsets.all(AppEspacio.lg),
        children: [
          const Text(
            'Todo lo que puedes consultar del negocio, '
            'en un solo lugar.',
            style: AppTexto.secundario,
          ),
          for (final g in grupos) ...[
            EncabezadoSeccion(titulo: g.titulo.toUpperCase()),
            for (final f in g.funciones) ...[
              Tarjeta(
                key: ValueKey('indice-${f.id}'),
                onTap: () => abrirFuncionLupa(context, f.id,
                    cerrarActual: false),
                child: Row(
                  children: [
                    IconoModuloBadge.naranja(f.icono,
                        tamanoIcono: 26),
                    const SizedBox(width: AppEspacio.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment:
                            CrossAxisAlignment.start,
                        children: [
                          Text(f.titulo,
                              style: AppTexto.subtitulo),
                          if (f.detalle != null) ...[
                            const SizedBox(height: 2),
                            Text(f.detalle!,
                                style: AppTexto.secundario),
                          ],
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right_rounded),
                  ],
                ),
              ),
              const SizedBox(height: AppEspacio.sm),
            ],
          ],
        ],
      ),
    );
  }
}
