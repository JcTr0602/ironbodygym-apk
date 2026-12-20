import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../../cliente_protegido.dart';
import '../../localdb.dart';
import '../../usuarios_apk.dart';
import '../../negocio.dart';
import '../../modelos/incidencia.dart';
import '../../tiempo.dart';
import '../app_bar.dart';
import '../componentes.dart';
import '../diseno.dart';
import '../../app_log.dart';
import '../../auth.dart';
import '../../errores_sync.dart';

/// Crear / editar incidencia.
/// v1.3.0
/// Auditoría Definitiva (B-22): la asignación que se guarda
/// al editar una incidencia (PURA, testeable).
///
/// Solo el dueño puede asignar a entrenadores (Jc 2026-10-16).
/// El no-dueño puede asignar a un cliente con su selección,
/// pero una asignación a ENTRENADOR vigente (puesta por el
/// dueño) se preserva SIEMPRE: antes, si el no-dueño elegía
/// «cliente», su selección sustituía la del dueño —
/// contradiciendo el texto de la propia pantalla («solo el
/// dueño puede cambiarlo») y el comentario de preservación.
String? asignadoAAlGuardar({
  required bool esDueno,
  required String? responsableElegido,
  required String? tipoResponsable,
  required String? asignadoExistente,
}) {
  if (esDueno) return responsableElegido;
  if (asignadoExistente != null &&
      asignadoExistente.startsWith('entrenador:')) {
    return asignadoExistente;
  }
  return tipoResponsable == 'cliente' ? responsableElegido : null;
}

/// 1.39 (G11-06): fecha inicial del selector de fecha límite,
/// ACOTADA al rango [hoy, ultimo]: una incidencia vencida trae
/// su fecha límite ANTES de hoy y pasarla tal cual hacía
/// lanzar a showDatePicker. Sin fecha guardada, hoy + 3 días
/// (el comportamiento anterior). PURO.
DateTime fechaInicialSelectorIncidencia({
  DateTime? fechaLimite,
  required DateTime hoy,
  required DateTime ultimo,
}) {
  final candidata = fechaLimite ?? hoy.add(const Duration(days: 3));
  if (candidata.isBefore(hoy)) return hoy;
  if (candidata.isAfter(ultimo)) return ultimo;
  return candidata;
}

class EditarIncidenciaScreen extends StatefulWidget {
  final Incidencia? existente;
  const EditarIncidenciaScreen({super.key, this.existente});

  @override
  State<EditarIncidenciaScreen> createState() => _EditarIncidenciaScreenState();
}

class _EditarIncidenciaScreenState extends State<EditarIncidenciaScreen> {
  final _formKey = GlobalKey<FormState>();
  final _ctrlDesc = TextEditingController();
  final _ctrlDetalle = TextEditingController();
  final _ctrlUbicacion = TextEditingController();

  List<TipoIncidencia> _tipos = [];
  String? _tipoId;
  String _prioridad = 'media';
  DateTime? _fechaLimite;
  bool _guardando = false;

  // v1.3.3: responsable de la incidencia.
  // Formato: 'entrenador:<username>:<Nombre>' | 'cliente:<id>:<Nombre>' | null
  String _tipoResponsable = 'ninguno'; // ninguno | entrenador | cliente
  String? _responsable;
  String? _entrenadorUsername;
  // P2#17: entrenadores desde usuarios_apk (meta local), no
  // hardcodeados. Cada entrada: {username, nombre}.
  List<Map<String, String>> _entrenadores = [];

  String _nombreEntrenador(String? username) {
    for (final e in _entrenadores) {
      if (e['username'] == username) return e['nombre'] ?? username ?? '';
    }
    if (username == null || username.isEmpty) return '';
    return '${username[0].toUpperCase()}${username.substring(1)}';
  }

  /// 1.36 H-C3 (136-1015, GF-050): la lista de
  /// entrenadores no se pudo LEER (no es lo mismo que
  /// «no hay meta»): se dice en pantalla.
  bool _entrenadoresNoLeidos = false;

  /// P-GES-16 (1.48): el entrenador asignado NO está en la
  /// lista viva (salió del equipo o la meta está vieja):
  /// se NOMBRA en pantalla — antes se sustituía en
  /// silencio por el primero de la lista y la incidencia
  /// cambiaba de responsable sin decirlo.
  /// 20×20 (S11-22, grupo «asignacion-ausente», decisión
  /// recogida del formulario de Jc del 2026-12-16): ya NO
  /// bloquea el guardado — la incidencia se guarda
  /// CONSERVANDO la asignación al responsable ausente
  /// (asignadoAAlGuardar la preserva tal cual); elegir
  /// otro responsable en el desplegable la actualiza.
  bool _entrenadorAusente = false;

  /// A10-34·n (SOL): generación de la carga de
  /// entrenadores — una recarga superada no pinta sobre
  /// las selecciones que el usuario hizo mientras tanto.
  int _genCargaEntrenadores = 0;

  Future<void> _cargarEntrenadores() async {
    final gen = ++_genCargaEntrenadores;
    final lista = <Map<String, String>>[];
    var falloLectura = false;
    try {
      // A10-16·n: lectura compartida (leerUsuariosApk);
      // el filtro de ESTA pantalla (username + nombre no
      // vacíos) y su respaldo fijo no cambian.
      for (final m in await leerUsuariosApk()) {
        final username = '${m['username'] ?? ''}'.toLowerCase();
        final nombre = '${m['nombre'] ?? m['username'] ?? ''}'.trim();
        if (username.isNotEmpty && nombre.isNotEmpty) {
          lista.add({'username': username, 'nombre': nombre});
        }
      }
    } catch (e) {
      // 1.36 H-C3 (136-1015, GF-050): el fallo se registra
      // y se DICE (bandera de pantalla), no se cae a la
      // lista fija en silencio.
      falloLectura = true;
      AppLog.error('incidencias', 'cargar_entrenadores_fallo', d: '$e');
    }
    // Respaldo solo si el meta falta: hoy solo existen Duany y
    // Gabriel en campo; sin meta no se puede inventar la lista.
    if (lista.isEmpty) {
      lista.addAll([
        {'username': 'duany', 'nombre': 'Duany'},
        {'username': 'gabriel', 'nombre': 'Gabriel'},
      ]);
    }
    // A10-34·n: solo pinta la carga vigente.
    if (!mounted || gen != _genCargaEntrenadores) return;
    setState(() {
      _entrenadoresNoLeidos = falloLectura;
      _entrenadores = lista;
      // A10-34·n: si el usuario eligió «entrenador»
      // MIENTRAS la lista cargaba, su selección quedó en
      // null (aún no había lista) pero el desplegable
      // pinta el primero: el mapeo id→username se
      // completa con ese mismo primero, para que lo
      // pintado y lo que se guardaría sean el mismo
      // responsable (antes la pantalla mostraba uno y el
      // guardado salía sin responsable).
      if (_tipoResponsable == 'entrenador' &&
          _entrenadorUsername == null &&
          lista.isNotEmpty) {
        _entrenadorUsername = lista.first['username'];
        _actualizarResponsable();
      }
      // Validar el responsable restaurado contra la lista
      // viva. P-GES-16: SIN sustitución silenciosa — el
      // ausente se nombra en pantalla (ver
      // _entrenadorAusente; 20×20 S11-22: no bloquea).
      _entrenadorAusente = _tipoResponsable == 'entrenador' &&
          _entrenadorUsername != null &&
          !lista.any((e) => e['username'] == _entrenadorUsername);
    });
  }

  int? _clienteId;
  String? _clienteNombre;
  final _ctrlBuscarCliente = TextEditingController();
  List<Map<String, dynamic>> _sugerenciasCliente = [];

  /// Solo el dueño puede asignar incidencias a entrenadores
  /// (decisión de Jc 2026-10-16: los entrenadores no se ponen
  /// incidencias entre ellos).
  bool get _esDueno => AuthService().isOwner;

  /// Parsea un asignado_a existente y restaura el estado del selector.
  void _restaurarResponsable(String? asignadoA) {
    _responsable = asignadoA;
    if (asignadoA == null || asignadoA.isEmpty) {
      _tipoResponsable = 'ninguno';
      return;
    }
    final partes = asignadoA.split(':');
    if (partes.length < 3) {
      _tipoResponsable = 'ninguno';
      _responsable = null;
      return;
    }
    if (partes[0] == 'entrenador') {
      _tipoResponsable = 'entrenador';
      // v1.3.3 (Argón): normalizar y validar; un valor inesperado
      // crashea el DropdownButtonFormField. La validación contra
      // la lista viva corre en _cargarEntrenadores.
      _entrenadorUsername = partes[1].toLowerCase();
    } else if (partes[0] == 'cliente') {
      _tipoResponsable = 'cliente';
      _clienteId = int.tryParse(partes[1]);
      _clienteNombre = partes.skip(2).join(':');
      _ctrlBuscarCliente.text = _clienteNombre ?? '';
    } else {
      _tipoResponsable = 'ninguno';
      _responsable = null;
    }
  }

  /// Reconstruye el string compuesto de responsable desde la selección.
  void _actualizarResponsable() {
    if (_tipoResponsable == 'entrenador' && _entrenadorUsername != null) {
      final nombre = _nombreEntrenador(_entrenadorUsername);
      _responsable = 'entrenador:$_entrenadorUsername:$nombre';
    } else if (_tipoResponsable == 'cliente' &&
        _clienteId != null &&
        _clienteNombre != null) {
      _responsable = 'cliente:$_clienteId:$_clienteNombre';
    } else {
      _responsable = null;
    }
  }

  // A10-10·n (OPT): debounce de la búsqueda de cliente —
  // el onChanged lanzaba la consulta al espejo en CADA
  // tecla; ahora la consulta sale tras una pausa breve de
  // tecleo (la lista final es la misma).
  Timer? _debounceBusquedaCliente;

  /// A10-29·n (SOL): generación de la búsqueda — una
  /// consulta lenta ya superada por otra más reciente no
  /// pinta sus resultados viejos al volver.
  int _genBusquedaCliente = 0;

  void _alCambiarBusquedaCliente(String q) {
    _debounceBusquedaCliente?.cancel();
    if (q.trim().length < 2) {
      // A10-29·n: invalidar la búsqueda en vuelo — su
      // respuesta no debe repoblar lo que se acaba de
      // limpiar.
      _genBusquedaCliente++;
      setState(() => _sugerenciasCliente = []);
      return;
    }
    _debounceBusquedaCliente = Timer(
        const Duration(milliseconds: 300), () => _buscarClientes(q));
  }

  Future<void> _buscarClientes(String q) async {
    final gen = ++_genBusquedaCliente;
    if (q.trim().length < 2) {
      setState(() => _sugerenciasCliente = []);
      return;
    }
    // v1.3.3 (Argón): usar buscarClientes de negocio.dart en vez de query
    // directa — la tabla espejo clientes no tiene columna 'nombre'.
    // P2#8-parte: fuera protegidos para un no-dueño.
    final rows = (await buscarClientes(q.trim()))
        .where((c) => !esVistaProtegida(c))
        .take(8)
        .toList();
    // A10-29·n: si otra búsqueda más reciente ya salió,
    // esta respuesta vieja no se pinta.
    if (mounted && gen == _genBusquedaCliente) {
      setState(() => _sugerenciasCliente = rows);
    }
  }

  @override
  void initState() {
    super.initState();
    final e = widget.existente;
    if (e != null) {
      _ctrlDesc.text = e.descripcion;
      _ctrlDetalle.text = e.detalle ?? '';
      _ctrlUbicacion.text = e.ubicacion ?? '';
      _tipoId = e.tipoId;
      _prioridad = e.prioridad;
      _fechaLimite = e.fechaLimite;
      // v1.3.3: restaurar responsable existente.
      _restaurarResponsable(e.asignadoA);
    }
    _cargarTipos();
    _cargarEntrenadores();
  }

  @override
  void dispose() {
    _debounceBusquedaCliente?.cancel();
    _ctrlDesc.dispose();
    _ctrlDetalle.dispose();
    _ctrlUbicacion.dispose();
    _ctrlBuscarCliente.dispose();
    super.dispose();
  }

  Future<void> _cargarTipos() async {
    // Yunque de App 1.31 (familia B-15): si la lectura falla,
    // el desplegable «Tipo» no puede quedar vacío y mudo —
    // bitácora + snack.
    try {
      await _cargarTiposDatos();
    } catch (e) {
      AppLog.error('incidencias', 'cargar_tipos_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(
            context,
            'No se pudieron cargar los tipos de incidencia: '
            '${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    }
  }

  Future<void> _cargarTiposDatos() async {
    final d = await LocalDb.instance.db;
    final rows = await d.query('incidencias_tipos',
        where: 'activo = 1', orderBy: 'orden');
    // 1.36 H-C3 (136-1014, GF-049): al EDITAR, el tipo
    // GUARDADO se conserva aunque esté inactivo (se suma a
    // la lista marcado como inactivo): antes la pantalla lo
    // sustituía en silencio por el primer activo y guardar
    // reasignaba la incidencia sin decirlo.
    final guardadoId = widget.existente?.tipoId;
    if (guardadoId != null && !rows.any((r) => '${r['id']}' == guardadoId)) {
      final extra = await d.query('incidencias_tipos',
          where: 'id = ?', whereArgs: [guardadoId], limit: 1);
      rows.addAll(extra);
    }
    if (mounted) {
      setState(() {
        _tipos = rows.map((m) => TipoIncidencia.fromMap(m)).toList();
        // Argón: no crashear si el tipo está inactivo.
        if (_tipos.isNotEmpty &&
            (_tipoId == null || !_tipos.any((t) => t.id == _tipoId))) {
          _tipoId = _tipos.first.id;
          // v1.3.2 (Argón #14): al abrir "Nueva", aplicar la plantilla
          // del tipo seleccionado por defecto.
          if (widget.existente == null) {
            _ctrlDesc.text = _tipos.first.plantillaDescripcion ?? '';
          }
        }
      });
    }
  }

  /// A10-19·n: la sección de responsable del formulario
  /// (segmentado, aviso de no-leídos, selector de
  /// entrenador, buscador y sugerencias de cliente), fuera
  /// del build: mismos handlers y mismo setState.
  List<Widget> _seccionResponsable() {
    return [
            // v1.3.3: Responsable de la incidencia
            const Text('Responsable',
                style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            // Auditoría Definitiva (C-7): si el valor restaurado
            // no tiene segmento visible (no-dueño con asignación
            // a entrenador puesta por el dueño: el segmento
            // 'entrenador' solo existe para el dueño), NO se
            // construye el selector — un SegmentedButton cuya
            // selección no está entre sus segmentos revienta en
            // debug y renderiza sin selección en release. En ese
            // caso manda el bloque de solo lectura de abajo.
            if (_esDueno || _tipoResponsable != 'entrenador')
              SegmentedButton<String>(
                segments: [
                  const ButtonSegment(
                      value: 'ninguno', label: Text('Sin asignar')),
                  // Solo el dueño puede asignar a entrenadores.
                  if (_esDueno)
                    const ButtonSegment(
                        value: 'entrenador', label: Text('Entrenador')),
                  const ButtonSegment(value: 'cliente', label: Text('Cliente')),
                ],
                selected: {_tipoResponsable},
                onSelectionChanged: (s) => setState(() {
                  _tipoResponsable = s.first;
                  // v1.3.3 (Argón): al elegir 'entrenador', inicializar
                  // con el primero de la lista viva para que Guardar
                  // directo no deje null.
                  _entrenadorUsername = _tipoResponsable == 'entrenador'
                      ? (_entrenadores.isNotEmpty
                          ? _entrenadores.first['username']
                          : null)
                      : null;
                  _clienteId = null;
                  _clienteNombre = null;
                  _ctrlBuscarCliente.clear();
                  _sugerenciasCliente = [];
                  _actualizarResponsable();
                }),
              ),
            // Si no es dueño y la incidencia ya trae entrenador asignado
            // (lo puso Jc), se muestra como solo lectura.
            if (!_esDueno && _tipoResponsable == 'entrenador') ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(AppEspacio.md),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadio.sm),
                  border: Border.all(color: Colors.grey.withValues(alpha: 0.4)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.person_rounded, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Asignado a: ${_nombreEntrenador(_entrenadorUsername)} (solo el dueño puede cambiarlo)',
                        style: AppTexto.secundario,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (_esDueno && _tipoResponsable == 'entrenador') ...[
              const SizedBox(height: 8),
              // 1.36 H-C3 (136-1015, GF-050): aviso en
              // pantalla si la lista no se pudo leer.
              if (_entrenadoresNoLeidos)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                      'No se pudo leer la lista de entrenadores; '
                      'se muestran los de siempre. Sincroniza y '
                      'reintenta si falta alguien.',
                      style: AppTexto.secundario
                          .copyWith(color: AppColores.alerta)),
                ),
              // P-GES-16: con el asignado ausente, el
              // desplegable lo muestra A ÉL (con su nombre)
              // en vez de saltar al primero de la lista.
              // 20×20 (S11-22): el aviso INFORMA sin
              // bloquear — guardar conserva la asignación.
              if (_entrenadorAusente)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                      'El entrenador asignado '
                      '(${_nombreEntrenador(_entrenadorUsername)}) '
                      'ya no está en la lista del equipo. Si '
                      'guardas sin tocar el responsable, la '
                      'incidencia conserva esta asignación; '
                      'elige otro responsable solo si quieres '
                      'cambiarla.',
                      style: AppTexto.secundario
                          .copyWith(color: AppColores.alerta)),
                ),
              SelectorIronForm<String>(
                valorInicial: _entrenadores
                        .any((e) => e['username'] == _entrenadorUsername)
                    ? _entrenadorUsername
                    : (_entrenadorAusente
                        ? _entrenadorUsername
                        : (_entrenadores.isNotEmpty
                            ? _entrenadores.first['username']
                            : null)),
                etiqueta: 'Entrenador',
                opciones: [
                  if (_entrenadorAusente && _entrenadorUsername != null)
                    OpcionSelector(_entrenadorUsername!,
                        '${_nombreEntrenador(_entrenadorUsername)} (ya no está en el equipo)'),
                  for (final e in _entrenadores)
                    // La lista solo admite filas con username
                    // no vacío (ver _cargarEntrenadores).
                    OpcionSelector(e['username']!, e['nombre'] ?? ''),
                ],
                alCambiar: (v) => setState(() {
                  _entrenadorUsername = v;
                  _entrenadorAusente = false;
                  _actualizarResponsable();
                }),
              ),
            ],
            if (_tipoResponsable == 'cliente') ...[
              const SizedBox(height: 8),
              TextFormField(
                controller: _ctrlBuscarCliente,
                decoration: const InputDecoration(
                  labelText: 'Buscar cliente',
                  hintText: 'Escribe al menos 2 letras',
                  prefixIcon: Icon(Icons.person_search_rounded),
                  border: OutlineInputBorder(),
                ),
                onChanged: _alCambiarBusquedaCliente,
              ),
              if (_sugerenciasCliente.isNotEmpty)
                _sugerenciasClienteWidget(),
              if (_clienteNombre != null)
                Padding(
                  padding: const EdgeInsets.only(top: AppEspacio.xs),
                  child: Chip(
                    avatar: const Icon(Icons.person_rounded, size: 16),
                    label: Text(_clienteNombre!),
                    onDeleted: () => setState(() {
                      _clienteId = null;
                      _clienteNombre = null;
                      _ctrlBuscarCliente.clear();
                      _actualizarResponsable();
                    }),
                  ),
                ),
            ],
    ];
  }

  /// A10-19·n: la lista de sugerencias de cliente del
  /// buscador de responsable.
  Widget _sugerenciasClienteWidget() {
    return Container(
                  margin: const EdgeInsets.only(top: AppEspacio.xs),
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.grey[700]!),
                    borderRadius: BorderRadius.circular(AppRadio.sm),
                  ),
                  child: Column(
                    children: _sugerenciasCliente.map((c) {
                      // A10-30·n: sin cast duro en build —
                      // el id del espejo puede venir como
                      // num o texto y reventaba la lista.
                      final sel = _clienteId ==
                          ((c['id'] as num?)?.toInt() ??
                              int.tryParse('${c['id'] ?? ''}'));
                      return ListTile(
                        dense: true,
                        title: Text('${c['nombre']}'),
                        trailing: sel
                            ? const Icon(Icons.check_rounded,
                                color: Colors.green)
                            : null,
                        onTap: () => setState(() {
                          _clienteId = c['id'] as int;
                          _clienteNombre = '${c['nombre']}';
                          _ctrlBuscarCliente.text = _clienteNombre!;
                          _sugerenciasCliente = [];
                          _actualizarResponsable();
                        }),
                      );
                    }).toList(),
                  ),
                );
  }

  @override
  Widget build(BuildContext context) {
    final editando = widget.existente != null;
    return Scaffold(
      appBar: appBarIron(
                editando ? 'Editar incidencia' : 'Nueva incidencia',
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(AppEspacio.lg),
          children: [
            // Tipo
            SelectorIronForm<String>(
              valorInicial: _tipoId,
              etiqueta: 'Tipo',
              opciones: _tipos
                  .map((t) => OpcionSelector(
                        t.id,
                        // 136-1014: el tipo inactivo se
                        // MUESTRA como tal.
                        t.activo ? t.nombre : '${t.nombre} (inactivo)',
                        icono: t.iconoData,
                        colorIcono: t.colorData,
                      ))
                  .toList(),
              alCambiar: (v) {
                if (v == null) return;
                // v1.3.2 (Argón): autocompletar descripción desde la
                // plantilla del tipo. Reemplaza si el campo está vacío
                // o si sigue siendo idéntico a la plantilla del tipo
                // anterior (cambio de tipo en caliente).
                final nuevoTipo = _tipos.firstWhere(
                  (t) => t.id == v,
                  orElse: () => _tipos.first,
                );
                final textoActual = _ctrlDesc.text.trim();
                final plantillaAnterior = _tipos
                        .where((t) => t.id == _tipoId)
                        .map((t) => (t.plantillaDescripcion ?? '').trim())
                        .firstOrNull ??
                    '';
                final plantillaNueva =
                    (nuevoTipo.plantillaDescripcion ?? '').trim();
                setState(() {
                  // v1.3.2 (Argón): reemplaza si está vacío o si sigue
                  // siendo la plantilla del tipo anterior (incluso si el
                  // nuevo tipo no tiene plantilla: limpia el texto viejo).
                  if (textoActual.isEmpty ||
                      (plantillaAnterior.isNotEmpty &&
                          textoActual == plantillaAnterior)) {
                    _ctrlDesc.text = plantillaNueva;
                  }
                  _tipoId = v;
                });
              },
            ),
            const SizedBox(height: 12),
            // Descripción
            TextFormField(
              controller: _ctrlDesc,
              decoration: const InputDecoration(
                labelText: 'Descripción *',
                hintText: 'Ej: Polea de la dorsal floja',
                border: OutlineInputBorder(),
              ),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'Requerido' : null,
            ),
            const SizedBox(height: 12),
            // Detalle
            TextFormField(
              controller: _ctrlDetalle,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Detalle',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            // Ubicación
            TextFormField(
              controller: _ctrlUbicacion,
              decoration: const InputDecoration(
                labelText: 'Ubicación en el gym',
                hintText: 'Ej: Sala de máquinas, pasillo',
                prefixIcon: Icon(Icons.place_rounded),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            ..._seccionResponsable(),
            const SizedBox(height: 12),
            // Prioridad
            const Text('Prioridad',
                style: TextStyle(fontWeight: FontWeight.w600)),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'baja', label: Text('Baja')),
                ButtonSegment(value: 'media', label: Text('Media')),
                ButtonSegment(value: 'alta', label: Text('Alta')),
              ],
              selected: {_prioridad},
              onSelectionChanged: (s) => setState(() => _prioridad = s.first),
            ),
            const SizedBox(height: 12),
            // Fecha límite
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.calendar_today_rounded),
              title: Text(_fechaLimite == null
                  ? 'Sin fecha límite'
                  : 'Límite: ${_fechaLimite!.day}/${_fechaLimite!.month}/${_fechaLimite!.year}'),
              trailing: _fechaLimite == null
                  ? TextButton(
                      onPressed: _elegirFecha, child: const Text('Elegir'))
                  : IconButton(
                      icon: const Icon(Icons.clear_rounded),
                      onPressed: () => setState(() => _fechaLimite = null),
                    ),
              onTap: _elegirFecha,
            ),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: _guardando ? null : _guardar,
              child: Text(_guardando
                  ? 'Guardando...'
                  : (editando ? 'Guardar cambios' : 'Crear incidencia')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _elegirFecha() async {
    // Yunque B (YB-CLI-07): los límites del selector son una
    // fecha de NEGOCIO (la fecha límite de la incidencia):
    // salen de ahoraHabana(), no del reloj del dispositivo —
    // con la zona del teléfono fuera de La Habana, el primer
    // día válido podía ser mañana-Habana o permitir «ayer».
    final hoy = ahoraHabana();
    final ultimo = hoy.add(const Duration(days: 365));
    final f = await showDatePicker(
      context: context,
      // 1.39 (G11-06): la fecha inicial se ACOTA al rango —
      // editar una incidencia VENCIDA pasaba su fecha límite
      // (anterior a hoy) como initialDate y el selector
      // lanzaba en vez de abrirse, justo al posponerla.
      initialDate: fechaInicialSelectorIncidencia(
          fechaLimite: _fechaLimite, hoy: hoy, ultimo: ultimo),
      firstDate: hoy,
      lastDate: ultimo,
    );
    // G11-06: guarda mounted tras la espera (la hacía falta
    // también aquí, misma familia que G11-07).
    if (f != null && mounted) {
      setState(() => _fechaLimite = f);
    }
  }

  Future<void> _guardar() async {
    // 20×20 (S11-22): con el asignado ausente TAMBIÉN se
    // guarda — queda sin efecto el bloqueo de P-GES-16.
    // Sin sustituto silencioso: si el responsable no se
    // tocó, asignadoAAlGuardar conserva la asignación
    // original tal cual quedó guardada.
    if (!_formKey.currentState!.validate()) return;
    setState(() => _guardando = true);
    try {
      // P2#17: timestamps persistidos en hora Habana, no del
      // dispositivo (el picker de fecha límite es solo UI y se deja).
      final ahora = isoHabana(ahoraHabana());
      final id = widget.existente?.id ?? const Uuid().v4();
      // Fix #10: version base para precondición OCC en el backend.
      final versionBase = widget.existente?.version ?? 0;
      final datos = {
        'id': id,
        'tipo': 'sync', // legacy (compatible con CHECK de Supabase)
        'tipo_id': _tipoId,
        'descripcion': _ctrlDesc.text.trim(),
        'detalle':
            _ctrlDetalle.text.trim().isEmpty ? null : _ctrlDetalle.text.trim(),
        'ubicacion': _ctrlUbicacion.text.trim().isEmpty
            ? null
            : _ctrlUbicacion.text.trim(),
        'prioridad': _prioridad,
        'fecha_limite': _fechaLimite?.toIso8601String(),
        // v1.3.3: responsable (entrenador:<username>:<Nombre> |
        // cliente:<id>:<Nombre> | null). La regla vive en
        // asignadoAAlGuardar (B-22): el no-dueño NUNCA sustituye
        // una asignación a entrenador vigente, ni eligiendo
        // «cliente» — antes esa elección la pisaba.
        'asignado_a': asignadoAAlGuardar(
          esDueno: _esDueno,
          responsableElegido: _responsable,
          tipoResponsable: _tipoResponsable,
          asignadoExistente: widget.existente?.asignadoA,
        ),
        'estado': widget.existente?.estado ?? 'pendiente',
        'creada_por': widget.existente?.creadaPor ??
            autorIncidenciaActual(
              displayName: AuthService().displayName,
              telegramId: AuthService().telegramId,
            ),
        'creada_en': widget.existente?.creadaEn?.toIso8601String() ?? ahora,
        'actualizado_en': ahora,
        'sync_estado': 'pending',
        // Fix #10 (Sol): preservar version para OCC, no resetear a 1.
        'version': (widget.existente?.version ?? 0) + 1,
        'sincronizada': 0,
      };
      // Fix #9 (Sol): mutación + encolado en una transacción.
      // Fix #10: incluir version_base como precondición OCC.
      final payloadOp = Map<String, dynamic>.from(datos);
      payloadOp['version_base'] = versionBase;
      final opUuid = const Uuid().v4();
      if (widget.existente != null) {
        // v1.3.2 (Argón #8): puede venir de otro móvil (solo mirror).
        await LocalDb.instance.asegurarIncidenciaLocal(widget.existente!.id);
        await LocalDb.instance.mutarYEncolar(
          tabla: 'incidencias_local',
          datos: datos,
          whereId: id,
          opUuid: opUuid,
          opTipo: 'editar_incidencia',
          opPayload: payloadOp,
        );
      } else {
        await LocalDb.instance.mutarYEncolar(
          tabla: 'incidencias_local',
          datos: datos,
          whereId: id,
          opUuid: opUuid,
          opTipo: 'crear_incidencia',
          opPayload: payloadOp,
          esInsert: true,
        );
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e, st) {
      // Auditoría Definitiva (C-4): el _guardar solo tenía
      // try/finally — un fallo de mutarYEncolar propagaba sin
      // aviso y el usuario no sabía si su incidencia se había
      // guardado (patrón R2-X1: bitácora + aviso visible, y la
      // pantalla NO se cierra: puede reintentar).
      AppLog.error('incidencias', 'guardar_fallo', d: '$e', stack: st);
      if (mounted) {
        mostrarSnack(context, 'Error: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) {
        setState(() => _guardando = false);
      }
    }
  }
}
