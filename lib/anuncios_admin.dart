/// 1.28 (M5, ítem fijo — Pieza G): modelos y funciones
/// puras del compositor de Anuncios del Panel. Los
/// anuncios viven en el servidor (tabla cliente_anuncios
/// de Supabase, Pieza S de la 0.18) y se administran por
/// las RPC admin_anuncio_* (guarda es_dueno() en el
/// servidor); aquí solo se interpreta su jsonb, sin
/// Flutter ni red, como el resto de paneles de la casa.
library;

/// Un anuncio tal como lo devuelve admin_anuncios_listar.
/// [desde]/[hasta] son los ISO crudos del servidor
/// (instantes UTC); null = sin límite por ese lado.
class AnuncioAdmin {
  final int id;
  final String? titulo;
  final String cuerpoMd;
  final String audiencia; // todos|clientes|invitados|especificos
  final List<int> clienteIds;
  final bool descartable;
  final String? desde;
  final String? hasta;
  final bool activo;
  final String creadoEn;
  final String actualizadoEn;

  /// VER-6 (audiencia por versión): el filtro de versión
  /// del anuncio — 'todas' (sin filtro), 'exacta' (solo
  /// esa versión registrada) o 'menor' (versiones
  /// registradas por debajo). [audienciaVersion] es la
  /// versión del filtro; con 'todas' va null. El servidor
  /// lo juzga contra la ultima_app_version registrada de
  /// cada cliente (y la del invitado, VER-7); quien no
  /// tiene versión registrada solo recibe los de 'todas'.
  final String audienciaVersionModo;
  final String? audienciaVersion;

  /// ANUNCIOS J-01/J-02/J-05/J-07: campos NUEVOS del
  /// servidor, todos OPCIONALES (degradación sin el SQL
  /// desplegado: si la fila no los trae, quedan en su
  /// valor neutro y nada cambia). [fijado] = el anuncio
  /// fijado arriba (máximo 1); [categoria] =
  /// aviso|oferta|urgente; el botón CTA (J-02) viaja en
  /// ctaTipo/ctaTexto/ctaDestino/ctaMensaje — ctaTipo en
  /// el vocabulario del EDITOR ('pantalla'|'whatsapp'|
  /// 'web'); la traducción al vocabulario del contrato
  /// SQL ('ruta_interna'|'url_https') vive en la
  /// frontera (parseo y _guardarReal); [imagenPath] es
  /// el path de la foto dentro del bucket
  /// anuncios-imagenes (J-07, clave `imagen_path`); los
  /// conteos de J-05 (vistos/cerrados) van null si el
  /// servidor no los expone. [traeCamposNuevos] marca
  /// que la fila SÍ traía alguna de estas claves: solo
  /// entonces anuncioReflejaGuardado las compara.
  final bool fijado;
  final String? categoria;
  final String? ctaTipo;
  final String? ctaTexto;
  final String? ctaDestino;
  final String? ctaMensaje;
  final String? imagenPath;

  /// RECONCILIA J-04/J-05 (contrato SQL final):
  /// [publicacionRevision] es la revisión de
  /// publicación vigente del anuncio; los conteos de
  /// acuses de ESA revisión bajan en la clave `acuses`
  /// de admin_anuncios_listar con las claves exactas
  /// visto_clientes / visto_invitados /
  /// descartado_clientes / descartado_invitados. Null
  /// si el servidor no los expone (sin el SQL).
  final int? publicacionRevision;
  final int? vistoClientes;
  final int? vistoInvitados;
  final int? descartadoClientes;
  final int? descartadoInvitados;
  final bool traeCamposNuevos;

  const AnuncioAdmin({
    required this.id,
    required this.titulo,
    required this.cuerpoMd,
    required this.audiencia,
    required this.clienteIds,
    required this.descartable,
    required this.desde,
    required this.hasta,
    required this.activo,
    required this.creadoEn,
    required this.actualizadoEn,
    this.audienciaVersionModo = 'todas',
    this.audienciaVersion,
    this.fijado = false,
    this.categoria,
    this.ctaTipo,
    this.ctaTexto,
    this.ctaDestino,
    this.ctaMensaje,
    this.imagenPath,
    this.publicacionRevision,
    this.vistoClientes,
    this.vistoInvitados,
    this.descartadoClientes,
    this.descartadoInvitados,
    this.traeCamposNuevos = false,
  });

  /// Estado de publicación en el instante [ahoraUtc]:
  /// 'retirado' (activo=false: el dueño lo apagó),
  /// 'expirado' (la ventana ya cerró), 'programado'
  /// (la ventana aún no abre) o 'visible' (los clientes
  /// a los que les toca lo están viendo ahora).
  String estadoEn(DateTime ahoraUtc) {
    if (!activo) return 'retirado';
    // ANUNCIOS P-19 (adjudicación AN-05): una ventana
    // guardada que no parsea NO es «visible»: antes
    // tryParse daba null en ambos lados y la función
    // caía a 'visible' (chip verde) mientras Clientes
    // ocultaba la fila. Estado propio, tras 'retirado'
    // (que sigue mandando, contrato gestion128_m5a).
    final d = desde == null ? null : DateTime.tryParse(desde!);
    final h = hasta == null ? null : DateTime.tryParse(hasta!);
    if ((desde != null && d == null) || (hasta != null && h == null)) {
      return 'ventana_invalida';
    }
    if (h != null && !ahoraUtc.isBefore(h)) return 'expirado';
    if (d != null && ahoraUtc.isBefore(d)) return 'programado';
    return 'visible';
  }

  /// La audiencia en texto corto para la tarjeta.
  String get audienciaTexto {
    final base = switch (audiencia) {
      'clientes' => 'Solo clientes',
      'invitados' => 'Solo invitados',
      'especificos' => 'Solo ${clienteIds.length} clientes',
      'todos' => 'Todos (clientes e invitados)',
      // A10-24·b: una audiencia que no se reconoce NO se
      // etiqueta como alcance total: afirmar «Todos» de
      // algo desconocido dice lo contrario de lo que se
      // sabe.
      _ => 'Audiencia sin especificar',
    };
    // VER-6: el filtro por versión se lee en la misma
    // línea (sin filtro, la línea queda como siempre).
    return switch (audienciaVersionModo) {
      'exacta' => '$base · solo la versión $audienciaVersion',
      'menor' => '$base · versiones anteriores a $audienciaVersion',
      // ANUNCIOS P-03: modo «mayor o igual» (el SQL lo
      // juzga con version_comparar(...) >= 0).
      'mayor_o_igual' =>
        '$base · versión $audienciaVersion o posteriores',
      _ => base,
    };
  }

  AnuncioAdmin conActivo(bool v) => AnuncioAdmin(
        id: id,
        titulo: titulo,
        cuerpoMd: cuerpoMd,
        audiencia: audiencia,
        clienteIds: clienteIds,
        descartable: descartable,
        desde: desde,
        hasta: hasta,
        activo: v,
        creadoEn: creadoEn,
        actualizadoEn: actualizadoEn,
        audienciaVersionModo: audienciaVersionModo,
        audienciaVersion: audienciaVersion,
        fijado: fijado,
        categoria: categoria,
        ctaTipo: ctaTipo,
        ctaTexto: ctaTexto,
        ctaDestino: ctaDestino,
        ctaMensaje: ctaMensaje,
        imagenPath: imagenPath,
        publicacionRevision: publicacionRevision,
        vistoClientes: vistoClientes,
        vistoInvitados: vistoInvitados,
        descartadoClientes: descartadoClientes,
        descartadoInvitados: descartadoInvitados,
        traeCamposNuevos: traeCamposNuevos,
      );
}

/// Lo que el formulario del compositor entrega al
/// guardar. [desdeHabana]/[hastaHabana] son wall-clock
/// de La Habana (lo que el dueño eligió en los
/// selectores); quien llama a la RPC los convierte a
/// instante con isoHabana. [id] null = anuncio nuevo.
class DatosAnuncio {
  final int? id;
  final String? titulo;
  final String cuerpoMd;
  final String audiencia;
  final List<int> clienteIds;
  final bool descartable;
  final DateTime? desdeHabana;
  final DateTime? hastaHabana;
  final bool activo;

  /// VER-6: el filtro por versión que el formulario
  /// eligió ('todas' por defecto = sin filtro, el
  /// comportamiento de siempre).
  final String audienciaVersionModo;
  final String? audienciaVersion;

  /// ANUNCIOS J-01/J-02/J-04/J-07: lo nuevo que el
  /// formulario puede pedir. Todo opcional y neutro por
  /// defecto: _guardarReal solo añade los parámetros
  /// nuevos a la RPC cuando alguno se usa, así un
  /// servidor sin el SQL desplegado sigue guardando los
  /// anuncios de siempre. [republicar] es J-04: volver a
  /// mostrar el anuncio a quienes ya lo cerraron.
  final bool fijado;
  final String? categoria;
  final String? ctaTipo;
  final String? ctaTexto;
  final String? ctaDestino;
  final String? ctaMensaje;
  final String? imagenPath;
  final bool republicar;

  /// G1 (push, adjudicación de notificaciones): «Enviar
  /// aviso al teléfono» — NO es un campo del anuncio ni
  /// se persiste en su fila: es la orden de ESTE
  /// guardado. Viaja como p_enviar_push y el servidor
  /// solo encola el push si el guardado PUBLICA (anuncio
  /// nuevo, o edición con [republicar]); editar sin
  /// re-publicar no empuja aunque venga encendido. Nace
  /// apagado siempre, también al editar (no se siembra
  /// de la fila: la fila no lo guarda).
  final bool enviarPush;

  const DatosAnuncio({
    required this.id,
    required this.titulo,
    required this.cuerpoMd,
    required this.audiencia,
    required this.clienteIds,
    required this.descartable,
    required this.desdeHabana,
    required this.hastaHabana,
    required this.activo,
    this.audienciaVersionModo = 'todas',
    this.audienciaVersion,
    this.fijado = false,
    this.categoria,
    this.ctaTipo,
    this.ctaTexto,
    this.ctaDestino,
    this.ctaMensaje,
    this.imagenPath,
    this.republicar = false,
    this.enviarPush = false,
  });

  /// 1.50 (A10-16·l): copia con otro imagenPath — la
  /// instantánea inmutable del guardado se completa con
  /// la ruta de la foto recién subida sin re-leer el
  /// formulario.
  DatosAnuncio conImagenPath(String? path) => DatosAnuncio(
        id: id,
        titulo: titulo,
        cuerpoMd: cuerpoMd,
        audiencia: audiencia,
        clienteIds: List<int>.of(clienteIds),
        descartable: descartable,
        desdeHabana: desdeHabana,
        hastaHabana: hastaHabana,
        activo: activo,
        audienciaVersionModo: audienciaVersionModo,
        audienciaVersion: audienciaVersion,
        fijado: fijado,
        categoria: categoria,
        ctaTipo: ctaTipo,
        ctaTexto: ctaTexto,
        ctaDestino: ctaDestino,
        ctaMensaje: ctaMensaje,
        imagenPath: path,
        republicar: republicar,
        enviarPush: enviarPush,
      );

  /// ¿Usa alguna opción que exige el SQL nuevo? Decide
  /// si _guardarReal adjunta los parámetros extendidos.
  bool get usaCamposNuevos =>
      fijado ||
      categoria != null ||
      ctaTipo != null ||
      // ANUNCIOS P1: el mensaje prellenado también
      // exige el SQL nuevo (p_cta_mensaje).
      ctaMensaje != null ||
      imagenPath != null ||
      republicar ||
      enviarPush;
}

/// ANUNCIOS P-02: serializa un anuncio al formato que
/// parseAnunciosAdmin entiende (el de admin_anuncios_listar),
/// para persistir la copia local del panel tras una
/// mutación hecha en memoria (Retirar/Reactivar) sin
/// esperar a la próxima revalidación de red.
Map<String, dynamic> anuncioAdminAJson(AnuncioAdmin a) => {
      'id': a.id,
      'titulo': a.titulo,
      'cuerpo_md': a.cuerpoMd,
      'audiencia': a.audiencia,
      'cliente_ids': a.clienteIds,
      'descartable': a.descartable,
      'desde': a.desde,
      'hasta': a.hasta,
      'activo': a.activo,
      'creado_en': a.creadoEn,
      'actualizado_en': a.actualizadoEn,
      'audiencia_version_modo': a.audienciaVersionModo,
      'audiencia_version': a.audienciaVersion,
      if (a.traeCamposNuevos) ...{
        'fijado': a.fijado,
        'categoria': a.categoria,
        'cta_tipo': a.ctaTipo,
        'cta_texto': a.ctaTexto,
        'cta_destino': a.ctaDestino,
        'cta_mensaje': a.ctaMensaje,
        'imagen_path': a.imagenPath,
        if (a.publicacionRevision != null)
          'publicacion_revision': a.publicacionRevision,
        'acuses': {
          'visto_clientes': a.vistoClientes,
          'visto_invitados': a.vistoInvitados,
          'descartado_clientes': a.descartadoClientes,
          'descartado_invitados': a.descartadoInvitados,
        },
      },
    };

/// La lista completa en el sobre {ok, anuncios} de la
/// copia local (publicador_cache).
Map<String, dynamic> jsonListaAnunciosAdmin(List<AnuncioAdmin> lista) => {
      'ok': true,
      'anuncios': [for (final a in lista) anuncioAdminAJson(a)],
    };

/// P-GES-67: la FASE de un anuncio como enum CERRADO con
/// su palabra. [AnuncioAdmin.estadoEn] sigue siendo la
/// fuente de verdad del cálculo; esta es la única
/// traducción a fase+palabra que la UI consume (antes cada
/// superficie interpretaba la cadena por su cuenta).
enum FaseAnuncio {
  visible('Visible ahora'),
  programado('Programado'),
  expirado('Expirado'),
  retirado('Retirado'),
  ventanaInvalida('Ventana no válida');

  const FaseAnuncio(this.palabra);

  /// La fase en palabra, para chips y filas.
  final String palabra;
}

/// La fase cerrada del anuncio en el instante [ahoraUtc].
FaseAnuncio faseDeAnuncio(AnuncioAdmin a, DateTime ahoraUtc) =>
    switch (a.estadoEn(ahoraUtc)) {
      'visible' => FaseAnuncio.visible,
      'programado' => FaseAnuncio.programado,
      'expirado' => FaseAnuncio.expirado,
      'ventana_invalida' => FaseAnuncio.ventanaInvalida,
      _ => FaseAnuncio.retirado,
    };

/// ANUNCIOS P-04: el alcance estimado de un anuncio
/// ANTES de guardar (cuántos lo verían y cuántos quedan
/// fuera por no tener versión registrada — la parte
/// accionable de A2: el silencio deja de ser invisible
/// para el dueño). Lo calcula la RPC del contrato SQL
/// final admin_anuncio_alcance (impl_tmp/SQL.md §3):
/// {ok, clientes:{total, verian, fuera_sin_version,
/// fuera_version_no_juzgable, fuera_por_version},
/// invitados:{…}, total_verian}. Si la RPC no existe,
/// el estimador devuelve null y el editor simplemente
/// no muestra el alcance, sin romperse.
class AlcanceAnuncio {
  /// Cuántos VERÍAN el anuncio (clientes / invitados).
  final int clientes;
  final int invitados;

  /// Fuera por no tener versión registrada (la suma de
  /// ambos grupos): lo que la pieza pide mostrar.
  final int sinVersion;

  /// P-GES-67: el DENOMINADOR de cada grupo (el total de
  /// la audiencia antes de filtros): un conteo sin
  /// denominador no dice cuánto es «mucho». 0 si el
  /// servidor no lo expone (la UI lo omite, no inventa).
  final int totalClientes;
  final int totalInvitados;

  const AlcanceAnuncio({
    required this.clientes,
    required this.invitados,
    required this.sinVersion,
    this.totalClientes = 0,
    this.totalInvitados = 0,
  });

  /// «X de T» de un grupo, o solo «X» si no hay
  /// denominador conocido.
  static String conDenominador(int verian, int total) =>
      total > 0 ? '$verian de $total' : '$verian';
}

/// Interpreta la respuesta de admin_anuncio_alcance en
/// su forma del contrato SQL final. Sin la forma
/// (respuesta de un servidor sin la RPC o basura) ⇒
/// null (sin alcance que mostrar).
AlcanceAnuncio? parseAlcanceAnuncio(Object? json) {
  if (json is! Map) return null;
  int? enteroDe(Object? v) {
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v);
    return null;
  }

  ({int verian, int sinVersion, int total})? grupo(Object? g) {
    if (g is! Map) return null;
    final verian = enteroDe(g['verian']);
    if (verian == null) return null;
    return (
      verian: verian,
      sinVersion: enteroDe(g['fuera_sin_version']) ?? 0,
      // P-GES-67: el denominador del grupo, si el
      // servidor lo expone.
      total: enteroDe(g['total']) ?? 0,
    );
  }

  final c = grupo(json['clientes']);
  final i = grupo(json['invitados']);
  if (c == null && i == null) return null;
  return AlcanceAnuncio(
    clientes: c?.verian ?? 0,
    invitados: i?.verian ?? 0,
    sinVersion: (c?.sinVersion ?? 0) + (i?.sinVersion ?? 0),
    totalClientes: c?.total ?? 0,
    totalInvitados: i?.total ?? 0,
  );
}

/// ANUNCIOS J-02: las pantallas de la app de Clientes a
/// las que un botón CTA «interno» puede llevar (rutas
/// conocidas; el carril de Clientes las resuelve).
const rutasCtaAnuncio = [
  'inicio',
  'vitrina',
  'entrenar',
  'plan',
  'progreso',
  'comunidad',
  'gympedia',
  'suplementos',
];

/// ANUNCIOS RECONCILIA (contrato SQL final, §3 J-02):
/// el vocabulario de cta_tipo del SERVIDOR es
/// 'ruta_interna'|'whatsapp'|'url_https' (CHECK de la
/// tabla y validación de admin_anuncio_guardar); el
/// editor trabaja con 'pantalla'|'whatsapp'|'web'. La
/// traducción vive SOLO en la frontera: al parsear lo
/// que baja y al armar lo que sube. Un tipo del
/// servidor desconocido se conserva tal cual (el
/// editor lo tratará como inválido al guardar, no se
/// inventa equivalencia).
String? ctaTipoEditorDesdeServidor(String? tipo) {
  switch (tipo) {
    case 'ruta_interna':
      return 'pantalla';
    case 'url_https':
      return 'web';
    default:
      return tipo;
  }
}

/// La inversa: tipo del editor → tipo del contrato SQL.
String? ctaTipoServidorDesdeEditor(String? tipo) {
  switch (tipo) {
    case 'pantalla':
      return 'ruta_interna';
    case 'web':
      return 'url_https';
    default:
      return tipo;
  }
}

/// ANUNCIOS J-02: valida el botón CTA del editor.
/// Devuelve el mensaje de error o null si está bien (o
/// si no hay botón). Web exige https; WhatsApp exige un
/// número (dígitos, con código de país); pantalla exige
/// una ruta conocida de [rutasCtaAnuncio].
String? errorCtaAnuncio({
  required String? tipo,
  required String? texto,
  required String? destino,
  String? mensaje,
}) {
  if (tipo == null) return null;
  if ((texto ?? '').trim().isEmpty) {
    return 'Escribe el texto del botón.';
  }
  // F1E-14: la validación local ES el contrato del
  // servidor (CTA_INVALIDO): texto de 1 a 40 caracteres y
  // WhatsApp de 8 a 15 dígitos. Sin estos topes, el editor
  // dejaba guardar lo que el servidor iba a rechazar.
  if ((texto ?? '').trim().length > 40) {
    return 'El texto del botón admite como máximo '
        '40 caracteres.';
  }
  final d = (destino ?? '').trim();
  switch (tipo) {
    case 'web':
      final uri = Uri.tryParse(d);
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
        return 'El destino web debe ser un enlace https://…';
      }
      return null;
    case 'whatsapp':
      final digitos = d.replaceAll(RegExp(r'\D'), '');
      if (digitos.length < 8 || digitos.length > 15) {
        return 'Escribe el número de WhatsApp del botón '
            '(de 8 a 15 dígitos, con código de país).';
      }
      return null;
    case 'pantalla':
      if (!rutasCtaAnuncio.contains(d)) {
        return 'Elige una pantalla conocida de la app.';
      }
      return null;
    default:
      return 'El tipo de botón no es válido.';
  }
}

/// ANUNCIOS J-08: plantillas locales del editor —
/// textos editables en el propio editor antes de
/// guardar (NO son campañas recurrentes: nada se
/// publica solo). 4 de partida: mantenimiento, llegada
/// de suplementos, cambio de horario y mensualidad.
const plantillasAnuncio = [
  (
    nombre: 'Mantenimiento',
    titulo: 'Mantenimiento en el gym',
    cuerpo: 'El gym estará **cerrado por mantenimiento** '
        'el día indicado. Disculpen las molestias: '
        'volvemos al día siguiente en el horario de siempre.',
  ),
  (
    nombre: 'Llegada de suplementos',
    titulo: '¡Llegó mercancía nueva!',
    cuerpo: 'Ya están en la Vitrina los suplementos '
        'nuevos. Pasa por el gym o escríbenos para '
        'reservar el tuyo: el stock es limitado.',
  ),
  (
    nombre: 'Cambio de horario',
    titulo: 'Cambio de horario',
    cuerpo: 'Desde esta semana el gym abre en un '
        '**horario nuevo**. Revísalo antes de venir a '
        'entrenar para que no pierdas tu sesión.',
  ),
  (
    nombre: 'Aviso de mensualidad',
    titulo: 'Recordatorio de mensualidad',
    cuerpo: 'Recuerda renovar tu mensualidad a tiempo '
        'para mantener tu cupo y tu precio. Si ya '
        'pagaste, ignora este aviso.',
  ),
];

/// ANUNCIOS J-10 (decisión de Jc: avisar, no bloquear):
/// detecta en el cuerpo lo que se verá mal o pesará en
/// el teléfono del cliente — tablas Markdown (se
/// aplastan en pantallas estrechas) e imágenes por
/// enlace (se descargan sin control). Devuelve los
/// avisos a mostrar en el editor ANTES de guardar; el
/// dueño puede publicar igual.
List<String> avisosContenidoAnuncio(String cuerpo) {
  final avisos = <String>[];
  final lineas = cuerpo.split('\n');
  var hayTabla = false;
  for (var i = 0; i < lineas.length && !hayTabla; i++) {
    final l = lineas[i].trim();
    if (l.startsWith('|') &&
        i + 1 < lineas.length &&
        RegExp(r'^\|?[\s:\-|]+\|?$')
            .hasMatch(lineas[i + 1].trim()) &&
        lineas[i + 1].contains('-')) {
      hayTabla = true;
    }
  }
  if (hayTabla) {
    avisos.add('El texto lleva una tabla: se verá '
        'aplastada en pantallas estrechas.');
  }
  if (RegExp(r'!\[[^\]]*\]\([^)]+\)').hasMatch(cuerpo)) {
    avisos.add('El texto lleva una imagen por enlace: '
        'pesará en el teléfono del cliente al abrir '
        'su pantalla principal.');
  }
  return avisos;
}

/// ANUNCIOS P-16: pliega un texto para buscar sin
/// sensibilidad a tildes ni mayúsculas («José» se
/// encuentra escribiendo «jose»). Cubre las vocales
/// acentuadas, la ü y la ñ del padrón.
/// 1.50 (A10-12·b): ESTA es la función CANÓNICA de
/// plegado de búsqueda/comparación de la app — la regla
/// de Comunidad: también descarta las marcas combinantes
/// U+0300–U+036F, así un «José» DESCOMPUESTO (letra +
/// U+0301, como llega de algunos teclados) encuentra lo
/// mismo que el compuesto. Los demás sitios delegan
/// aquí; no crear otra copia.
String plegarTextoBusqueda(String s) {
  const mapa = {
    'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a',
    'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e',
    'í': 'i', 'ì': 'i', 'ï': 'i', 'î': 'i',
    'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o',
    'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u',
    'ñ': 'n', 'ç': 'c',
  };
  final b = StringBuffer();
  for (final r in s.toLowerCase().runes) {
    if (r >= 0x0300 && r <= 0x036F) continue;
    final ch = String.fromCharCode(r);
    b.write(mapa[ch] ?? ch);
  }
  return b.toString();
}

int _enteroPos(Object? v) {
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? 0;
  return 0;
}

String _texto(Object? v) => v == null ? '' : '$v';

/// Corrección A2-D3 (auditorías 1.28): la ventana del
/// anuncio entra al modelo SIN parseos duros. Un
/// desde/hasta vacío o no-ISO (un anuncio viejo, editado
/// por SQL o con el reloj cambiado) dejaba al panel con
/// un DateTime.parse duro que lanzaba en el PRIMER frame:
/// la pantalla de anuncios quedaba inabrible y el anuncio
/// ni siquiera se podía borrar desde la app.
/// 1.39 (Argón M6-07): la cadena NO vacía se CONSERVA tal
/// cual aunque no se entienda. Convertirla a null (la
/// forma A2-D3) hacía la ventana corrupta indistinguible
/// de «sin ventana»: la tarjeta no podía avisar, la
/// guarda del editor que bloquea guardar sobre una
/// ventana inválida quedaba inalcanzable y al guardar se
/// sobrescribía la ventana con null EN SILENCIO. Con la
/// cadena cruda conservada, todo consumidor parsea con
/// tryParse (nadie lanza) y la corrupción se VE y se
/// puede corregir; vacío sigue siendo null (sin ventana).
String? _isoVentana(Object? v) {
  final s = v?.toString().trim() ?? '';
  if (s.isEmpty) return null;
  return s;
}

/// 1.39 (Argón M6-05): ¿la fila [actual] (recién bajada
/// del servidor) refleja EXACTAMENTE el guardado
/// [enviado]? La comprobación tras un fallo de transporte
/// comparaba solo cuerpo+activo en edición (y ni los
/// destinatarios ni la ventana en creación): un cambio
/// de audiencia, título, destinatarios, descartable o
/// ventana que NO aterrizó se declaraba «guardado» y el
/// dueño no reintentaba nunca. Ahora se comparan TODOS
/// los campos que el formulario puede tocar; la ventana
/// se compara como INSTANTE (el servidor la devuelve en
/// UTC y el formulario la envía con el offset de La
/// Habana: la misma hora, otra escritura). Una ventana
/// corrupta en la fila (cadena no vacía que no parsea)
/// NUNCA cuenta como reflejo de una ventana válida.
/// [desdeIsoEnviado]/[hastaIsoEnviado] son los ISO que
/// la RPC recibió (o null si ese lado va sin ventana).
/// ANUNCIOS P-08 (adjudicación AN-04): el saneamiento
/// EXACTO que la RPC viva admin_anuncio_guardar aplica
/// al título: fuera caracteres de control, trim y corte
/// a 120. Se aplica a AMBOS lados al comparar un
/// guardado, para que un título pegado de 130 caracteres
/// que el servidor sí guardó (truncado) no se declare
/// «sin confirmar» (y el dueño no lo cree duplicado).
String tituloSaneadoRpc(String? t) {
  var s = (t ?? '').replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '');
  s = s.trim();
  if (s.length > 120) s = s.substring(0, 120);
  return s;
}

/// ANUNCIOS P-08: el saneamiento del cuerpo en la RPC
/// viva: fuera caracteres de control EXCEPTO \n y \t
/// (un cuerpo pegado desde un procesador de textos trae
/// controles que el servidor quita; comparar el crudo
/// contra el guardado daba el mismo falso «no guardado»).
String cuerpoSaneadoRpc(String c) =>
    c.replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]'), '');

bool anuncioReflejaGuardado({
  required AnuncioAdmin actual,
  required DatosAnuncio enviado,
  required String? desdeIsoEnviado,
  required String? hastaIsoEnviado,
}) {
  String? normTitulo(String? t) {
    final s = tituloSaneadoRpc(t);
    return s.isEmpty ? null : s;
  }

  if (normTitulo(actual.titulo) != normTitulo(enviado.titulo)) {
    return false;
  }
  if (cuerpoSaneadoRpc(actual.cuerpoMd) !=
      cuerpoSaneadoRpc(enviado.cuerpoMd)) {
    return false;
  }
  if (actual.audiencia != enviado.audiencia) return false;
  final idsActual = actual.clienteIds.toSet();
  final idsEnviado = enviado.clienteIds.toSet();
  if (idsActual.length != idsEnviado.length ||
      !idsActual.containsAll(idsEnviado)) {
    return false;
  }
  if (actual.descartable != enviado.descartable) return false;
  if (actual.activo != enviado.activo) return false;
  // VER-6: el filtro por versión también se refleja o
  // no se guardó (con 'todas' el servidor guarda la
  // versión en null: la comparación lo normaliza igual).
  if (actual.audienciaVersionModo != enviado.audienciaVersionModo) {
    return false;
  }
  final versionFila = (actual.audienciaVersion ?? '').trim();
  final versionEnviada = enviado.audienciaVersionModo == 'todas'
      ? ''
      : (enviado.audienciaVersion ?? '').trim();
  if (versionFila != versionEnviada) return false;
  // ANUNCIOS J-01/J-02/J-07: los campos nuevos solo se
  // comparan si la fila los trae (un servidor sin el SQL
  // no puede reflejarlos y compararlos daría un falso
  // «sin confirmar» en cada guardado con opciones).
  if (actual.traeCamposNuevos) {
    if (actual.fijado != enviado.fijado) return false;
    if (actual.categoria != enviado.categoria) return false;
    if (actual.ctaTipo != enviado.ctaTipo) return false;
    if (actual.ctaTexto != enviado.ctaTexto) return false;
    if (actual.ctaDestino != enviado.ctaDestino) return false;
    // ANUNCIOS P1: el mensaje prellenado también se
    // verifica contra la fila recargada.
    if (actual.ctaMensaje != enviado.ctaMensaje) return false;
    if (actual.imagenPath != enviado.imagenPath) return false;
  }
  return _mismaVentana(actual.desde, desdeIsoEnviado) &&
      _mismaVentana(actual.hasta, hastaIsoEnviado);
}

bool _mismaVentana(String? fila, String? enviadoIso) {
  final a = (fila ?? '').trim();
  final b = (enviadoIso ?? '').trim();
  if (a.isEmpty && b.isEmpty) return true;
  if (a.isEmpty != b.isEmpty) return false;
  final da = DateTime.tryParse(a);
  final db = DateTime.tryParse(b);
  if (da == null || db == null) return false;
  return da.toUtc().isAtSameMomentAs(db.toUtc());
}

/// Interpreta el jsonb de admin_anuncios_listar
/// ({ok, anuncios:[...]}). Tolerante como el resto de
/// paneles: una fila rara se salta; una fila sin id
/// positivo no puede editarse ni borrarse, fuera.
List<AnuncioAdmin> parseAnunciosAdmin(Object? json) {
  if (json is! Map) return const [];
  // A10-19·b: un ok explícito no true manda — la lista que
  // acompañe a un fallo no se parsea como si fuera buena.
  if (json.containsKey('ok') && json['ok'] != true) return const [];
  final crudos = json['anuncios'];
  if (crudos is! List) return const [];
  final out = <AnuncioAdmin>[];
  for (final e in crudos) {
    if (e is! Map) continue;
    final id = _enteroPos(e['id']);
    if (id <= 0) continue;
    final ids = <int>[];
    final crudosIds = e['cliente_ids'];
    if (crudosIds is List) {
      for (final x in crudosIds) {
        final n = _enteroPos(x);
        if (n > 0 && !ids.contains(n)) ids.add(n);
      }
    }
    final tituloCrudo = e['titulo']?.toString().trim();
    final modoVersion = _texto(e['audiencia_version_modo']);
    final versionCruda = e['audiencia_version']?.toString().trim();
    // ANUNCIOS J-01/J-02/J-05/J-07: campos nuevos,
    // opcionales. Sin las claves (servidor sin el SQL),
    // todo queda neutro y traeCamposNuevos = false.
    String? textoOpcional(String clave) {
      final v = e[clave]?.toString().trim();
      return (v == null || v.isEmpty) ? null : v;
    }

    // RECONCILIA J-05: los conteos viven SOLO en el
    // mapa `acuses` del contrato, con sus 4 claves
    // exactas; sin el mapa, todos null (sin línea).
    int? acuseOpcional(String clave) {
      final acuses = e['acuses'];
      if (acuses is! Map) return null;
      final v = acuses[clave];
      if (v is num) return v.toInt();
      if (v is String) return int.tryParse(v);
      return null;
    }

    int? enteroOpcional(String clave) {
      final v = e[clave];
      if (v is num) return v.toInt();
      if (v is String) return int.tryParse(v);
      return null;
    }

    final traeNuevos = e.containsKey('fijado') ||
        e.containsKey('categoria') ||
        e.containsKey('cta_tipo') ||
        e.containsKey('imagen_path') ||
        e.containsKey('imagen_url') ||
        e.containsKey('publicacion_revision') ||
        e.containsKey('acuses');
    final categoriaCruda = textoOpcional('categoria');
    out.add(AnuncioAdmin(
      id: id,
      titulo: (tituloCrudo == null || tituloCrudo.isEmpty)
          ? null
          : tituloCrudo,
      cuerpoMd: _texto(e['cuerpo_md']),
      // 20×20 T3 · M17-04: una audiencia AUSENTE ya no se
      // parsea como 'todos' — contradecía la protección
      // anti-alcance-total de audienciaTexto (A10-24·b):
      // lo que no consta queda sin especificar y la
      // tarjeta lo dice así, nunca «Todos» por defecto.
      audiencia: _texto(e['audiencia']),
      clienteIds: ids,
      descartable: e['descartable'] != false,
      desde: _isoVentana(e['desde']),
      hasta: _isoVentana(e['hasta']),
      activo: e['activo'] != false,
      creadoEn: _texto(e['creado_en']),
      actualizadoEn: _texto(e['actualizado_en']),
      // VER-6: un modo desconocido (o ausente, en un
      // servidor viejo) se lee como 'todas': sin filtro.
      audienciaVersionModo: (modoVersion == 'exacta' ||
              modoVersion == 'menor' ||
              // ANUNCIOS P-03: el modo nuevo entra en la
              // lista conocida; sin esto se leía 'todas'.
              modoVersion == 'mayor_o_igual')
          ? modoVersion
          : 'todas',
      audienciaVersion:
          (versionCruda == null || versionCruda.isEmpty)
              ? null
              : versionCruda,
      fijado: e['fijado'] == true,
      categoria: (categoriaCruda == 'aviso' ||
              categoriaCruda == 'oferta' ||
              categoriaCruda == 'urgente')
          ? categoriaCruda
          : null,
      ctaTipo: ctaTipoEditorDesdeServidor(textoOpcional('cta_tipo')),
      ctaTexto: textoOpcional('cta_texto'),
      ctaDestino: textoOpcional('cta_destino'),
      ctaMensaje: textoOpcional('cta_mensaje'),
      // Contrato SQL final: la clave es imagen_path
      // (path en el bucket); imagen_url queda como
      // compatibilidad con copias locales viejas.
      imagenPath:
          textoOpcional('imagen_path') ?? textoOpcional('imagen_url'),
      publicacionRevision: enteroOpcional('publicacion_revision'),
      vistoClientes: acuseOpcional('visto_clientes'),
      vistoInvitados: acuseOpcional('visto_invitados'),
      descartadoClientes: acuseOpcional('descartado_clientes'),
      descartadoInvitados: acuseOpcional('descartado_invitados'),
      traeCamposNuevos: traeNuevos,
    ));
  }
  return out;
}

/// Mensaje honesto para el código de error de las RPC
/// admin_anuncio_* (la guarda es_dueno() y las
/// validaciones viven en el servidor; la app traduce,
/// no sustituye). Un código desconocido NUNCA se muestra
/// crudo: sale la frase humana genérica (Yunque
/// Exhaustivo 1.35, P-02; adjudicación de Jc
/// 2026-11-17, bloque J-2a de la 1.36 — antes la rama
/// por defecto enseñaba el código tal cual y ese era el
/// contrato fijado por gestion128_m5a_test).
String mensajeErrorAnuncio(String? codigo) {
  switch (codigo) {
    case 'SOLO_DUENO':
      return 'Solo el dueño puede gestionar los anuncios.';
    case 'AUDIENCIA_INVALIDA':
      return 'La audiencia elegida no es válida.';
    case 'MODO_VERSION_INVALIDO':
      return 'El modo de audiencia por versión no es válido.';
    case 'VERSION_INVALIDA':
      return 'La versión de la audiencia no es válida '
          '(escribe algo como 1.0 o 0.12.0).';
    case 'CUERPO_INVALIDO':
      return 'El texto del anuncio debe tener entre 1 y '
          '4000 caracteres.';
    case 'SIN_DESTINATARIOS':
      return 'Elige al menos un cliente para este anuncio.';
    case 'CATEGORIA_INVALIDA':
      // RECONCILIA (contrato SQL final): la categoría
      // debe ser aviso, oferta o urgente.
      return 'La categoría elegida no es válida '
          '(debe ser aviso, oferta o urgente).';
    case 'CTA_INVALIDO':
      // El botón no cumple el contrato: texto de 1 a 40
      // caracteres, web solo https://, WhatsApp un
      // número de 8 a 15 dígitos y pantalla sin
      // espacios; o falta alguna de sus tres partes.
      return 'El botón del anuncio no es válido: revisa '
          'su texto (1 a 40 caracteres) y su destino '
          '(web: un enlace https://…; WhatsApp: un '
          'número de 8 a 15 dígitos).';
    case 'IMAGEN_INVALIDA':
      return 'La foto del anuncio no es válida: su '
          'referencia en el servidor está mal formada.';
    case 'FILTRO_INVALIDO':
      return 'El filtro de la lista de anuncios no es '
          'válido.';
    case 'VENTANA_INVALIDA':
      return 'La fecha «hasta» debe ser posterior a «desde».';
    case 'NO_EXISTE':
      return 'Ese anuncio ya no existe en el servidor.';
    case 'SERVIDOR_SIN_SOPORTE':
      // ANUNCIOS J-01: se pidieron opciones nuevas
      // (fijado, categoría, botón, imagen o re-mostrar)
      // y el servidor aún no las admite.
      // G1: el aviso al teléfono también es opción nueva
      // (p_enviar_push vive en la firma extendida).
      return 'El servidor aún no admite las opciones '
          'nuevas de anuncios (fijado, categoría, botón, '
          'imagen, volver a mostrar o enviar aviso al '
          'teléfono). Quítalas para guardar el anuncio '
          'como siempre.';
    case 'SIN_CONFIRMAR':
      // Corrección A4-D4: la respuesta se perdió y ni
      // recargando se pudo comprobar si el guardado
      // aterrizó: no se afirma ni que se guardó ni que
      // no — se pide mirar la lista antes de repetirlo
      // (repetirlo a ciegas era el duplicado).
      return 'La respuesta del servidor se perdió y no '
          'se pudo comprobar si se guardó. Revisa la '
          'lista: si el anuncio ya está, no lo crees '
          'otra vez.';
    case null:
    case '':
      return 'El servidor no aplicó el cambio.';
    default:
      // P-02 (adjudicación de Jc 2026-11-17): un código
      // que la app aún no conoce es un identificador
      // interno, no un mensaje para el dueño.
      return 'El servidor no aceptó el anuncio. Revisa '
          'el texto e inténtalo de nuevo.';
  }
}
