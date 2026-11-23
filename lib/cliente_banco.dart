/// Cliente del banco de pruebas (1.39, G-G-02).
///
/// La cuenta «Prueba Banco» solo trabaja con SUS
/// clientes: los creados por ella, cuyo nombre empieza
/// por «Prueba Banco» (protocolo del banco: tel
/// 510000xx, aislamiento con conteos idénticos al abrir
/// y cerrar la corrida). La barrera dura vive en el
/// servidor (`_barrera_banco`); esto de aquí es la cara:
/// que la app no OFREZCA a esa sesión el padrón real
/// (Directorio, lupa, selectores de venta), para que ni
/// un toque equivocado encole una op contra un cliente
/// real que el puente rebotaría con ruido en la cola.
///
/// Predicados PUROS sobre el dato, en el espíritu de
/// `cliente_protegido.dart`: la sesión entra como dato
/// (`sesionBanco`, de `AuthService.esSesionBanco`) para
/// poder fijarlos en tests sin sesión.
library;

/// ¿El nombre visible es de un cliente del banco de
/// pruebas? Normalizado (trim + minúsculas): «Prueba
/// Banco …» en cualquier capitalización. El prefijo
/// lleva el espacio: «PruebaBanco» no es un cliente
/// del banco, y un nombre que solo CONTENGA la frase
/// («Laura Prueba Banco») tampoco — la convención del
/// protocolo es el nombre EMPEZANDO por «Prueba
/// Banco».
bool esNombreClienteBanco(String nombre) =>
    nombre.trim().toLowerCase().startsWith('prueba banco');

/// El padrón OFRECIBLE según la sesión: con sesión del
/// banco solo pasan los clientes «Prueba Banco …»;
/// con cualquier otra sesión la lista pasa INTACTA
/// (la misma lista, sin copiar ni filtrar: para
/// Duany/Gabriel/Jc nada cambia).
List<Map<String, dynamic>> padronOfrecibleBanco(
    List<Map<String, dynamic>> clientes,
    {required bool sesionBanco}) {
  if (!sesionBanco) return clientes;
  return clientes
      .where((c) => esNombreClienteBanco('${c['nombre'] ?? ''}'))
      .toList();
}
