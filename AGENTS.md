INSTRUCCIONES PARA EL PROYECTO IOS NATIVO — TEACHLOG
====================================================

Contexto documental
-------------------

- `iosProject/instructionsIos.txt` contiene el plan técnico y las diferencias
  entre Android e iOS.
- `iosProject/Reference/` contiene contratos funcionales, navegación, backend,
  persistencia y salud tomados del proyecto Android.
- `iosProject/Sources/` contiene modelos Swift y contratos Codable iniciales.
- `connections.txt` contiene el identificador confirmado del formulario y los
  campos de conexión. Las URLs de producción siguen pendientes.
- El código Android actual es la referencia de comportamiento cuando un detalle
  no esté cubierto por estos documentos.
- Si los documentos contradicen el código vigente o entre sí, informar la
  contradicción antes de implementar y no decidir silenciosamente.

Reglas generales de trabajo
---------------------------

Cuando trabajes con código:

- Antes de modificar código, analiza el contexto y los archivos relacionados.
- Indica siempre la ruta completa relativa al proyecto de cada archivo que vas
  a modificar.
- No realices refactors, optimizaciones ni mejoras no solicitadas.
- No cambies decisiones arquitectónicas existentes sin consultarme primero.
- Si detectas un problema fuera del alcance de la tarea, infórmalo pero no lo
  corrijas.
- Prefiere cambios pequeños, incrementales y verificables.
- No inventes archivos, métodos, tipos, entidades, endpoints ni respuestas:
  comprueba primero que existen en el repositorio o contrato.
- Antes de una tarea que afecte varios componentes, presenta el plan y la lista
  inicial de archivos involucrados.
- Después de modificar código, ejecuta las validaciones apropiadas con Xcode o
  `xcodebuild`.
- Informa qué archivos modificaste y qué cambió en cada uno.
- Si una instrucción contradice una decisión documentada, indícalo antes de
  modificar código.
- No cambies versiones mínimas de iOS, configuración de firma, bundle identifier,
  entitlements o capabilities sin informar previamente las consecuencias.
- No agregues dependencias de terceros si Foundation o los frameworks nativos
  cubren correctamente la necesidad, salvo autorización explícita.
- No modifiques el contrato backend para adaptarlo a iOS sin acuerdo previo.
- No copies literalmente implementaciones Android cuando exista una primitiva
  nativa diferente en iOS.
- Mantén Clean Architecture.

Reglas de estilo de comunicación
--------------------------------

- No uses emojis.
- Usa comunicación técnica, directa, precisa y concisa.
- No uses lenguaje persuasivo, motivacional, emocional o complaciente.
- No uses expresiones de entusiasmo, felicitación o validación innecesaria.
- No introduzcas ni cierres respuestas con frases de cortesía innecesarias.
- No repitas la solicitud del usuario.
- No expliques conceptos que no sean necesarios para resolver la tarea.
- No agregues recomendaciones fuera del alcance salvo que eviten un error.
- Cuando exista una secuencia, preséntala paso a paso.
- Distingue análisis, modificación propuesta, validaciones y resultado.
- No omitas información técnicamente necesaria para reducir longitud.
- Presenta hechos, consecuencias y alternativas de forma neutral.

Reglas técnicas de iOS
----------------------

- Lenguaje: Swift 6 o la versión fijada por el proyecto Xcode.
- Interfaz: SwiftUI.
- Navegación: `TabView`, `NavigationStack`, `sheet` y `fullScreenCover` según la
  jerarquía funcional; no convertir cada estado en una vista raíz independiente.
- Concurrencia: async/await, tipos `Sendable`, actores para estado mutable
  compartido y `@MainActor` para presentación.
- Observación: usar Observation (`@Observable`) cuando la versión mínima lo
  permita; respetar la solución existente si el proyecto ya usa ObservableObject.
- Red: URLSession y Codable.
- Credenciales: Keychain. No guardar tokens ni contraseñas en UserDefaults,
  SwiftData, logs o archivos de texto.
- Persistencia de dominio: SwiftData si el deployment target es iOS 17 o mayor;
  no migrar a Core Data ni otra base sin consulta.
- Tareas diferidas: BGTaskScheduler y sincronización oportunista al abrir la app
  o recuperar conexión. No asumir periodicidad exacta.
- Salud: HealthKit. No usar Health Connect ni APIs Android.
- Recursos: Assets.xcassets y SF Symbols. No incorporar VectorDrawable XML.
- Fechas: persistir instantes absolutos como `Date` y conservar la zona horaria
  seleccionada cuando sea parte del flujo retrospectivo.
- Red: enviar RFC 3339/ISO 8601 en UTC, aceptando fracciones de segundo.
- Accesibilidad: soportar VoiceOver, Dynamic Type, contraste, Reduce Motion y
  tamaños táctiles adecuados.
- No registrar datos de salud, JWT, refresh tokens ni contraseñas.

Separación Clean Architecture
-----------------------------

    Presentation
        SwiftUI Views, estados y ViewModels/@Observable
            |
    Domain
        modelos, invariantes, casos de uso y protocolos de repositorio
            |
    Data
        implementaciones de repositorios y mappers
          /       |        \
    Network   Persistence   HealthKit

- Domain no importa SwiftUI, SwiftData, HealthKit ni detalles de URLSession.
- Presentation no usa directamente DTO, entidades SwiftData ni HKSample.
- Network conserva exactamente el contrato JSON y lo mapea al dominio.
- Persistence conserva el esquema local y lo mapea al dominio.
- HealthKit se encapsula detrás de protocolos del dominio/data.
- No combinar estado funcional, clasificación y sincronización en un solo enum.

DISEÑO FUNCIONAL ACORDADO
=========================

1. Objetivo general
-------------------

La aplicación permite al docente registrar el tiempo dedicado a actividades
académicas con la menor fricción posible.

Principio central: capturar el intervalo temporal primero y clasificar o corregir
durante la sesión o posteriormente.

La interfaz no expone conceptos técnicos como eventos, segmentos, timeline,
ActivityDefinition, SessionStarted, outbox o anchor. Para el usuario se habla de
sesiones, actividades, distribución del tiempo, historial y sincronización.

2. Inicio y onboarding obligatorio
-----------------------------------

    App
      -> ¿hay credenciales válidas?
         -> no: Login
         -> sí: consultar onboarding del usuario
             -> pendiente: encuesta inicial
             -> completado: Main/Home

- El estado del onboarding pertenece al usuario y se persiste en backend.
- No usar una marca de primera instalación como fuente de verdad.
- Encuesta inicial y perfil son conceptos diferentes.
- El identificador confirmado del formulario está en `connections.txt`.
- Access token y refresh token se guardan en Keychain.
- Ante 401 se realiza un único refresh coordinado y un único reintento.
- Un fallo definitivo de refresh elimina credenciales pero conserva outboxes.

3. Navegación principal
-----------------------

Usar un `TabView` con únicamente:

- Inicio.
- Historial.
- Perfil.

“Sugerir actividad” no es una pestaña. Se abre desde el selector de actividades.
Los flujos secundarios usan NavigationStack o sheets según corresponda.

4. Home / Inicio
----------------

Sin sesión activa:

- Acción principal: “Iniciar sesión”.
- Acción secundaria: “Registrar actividad pasada”.
- Mostrar pendientes solo cuando existan.
- Mostrar sesiones recientes.

Con sesión activa:

- Indicar claramente que existe una sesión en curso.
- Mostrar cronómetro y hora de inicio.
- Mostrar actividad actual o “Sin especificar”.
- Permitir cambiar actividad, pausar y finalizar.
- Mantener información secundaria sin competir con las acciones principales.

La pantalla debe responder inmediatamente: “¿Estoy registrando tiempo?”.

5. Inicio de una sesión
-----------------------

- La selección de actividad es opcional.
- Se puede iniciar inmediatamente sin actividad.
- Se puede seleccionar una actividad antes de iniciar.
- Internamente una sesión puede comenzar sin segmento asociado.
- No forzar la creación de un segmento ficticio para representar tiempo sin
  clasificar.

6. Cronómetro
-------------

- Es una representación visual de la sesión activa.
- Muestra tiempo transcurrido y hora de inicio.
- No es fuente de verdad.
- El tiempo se deriva de timestamps, pausas y distribución.
- No persistir ni enviar un contador cada segundo.
- Usar `TimelineView` o un timer de presentación únicamente para refrescar UI.
- Al relanzar la app, reconstruir el valor desde los datos persistidos.
- El funcionamiento no debe depender de que iOS mantenga la app ejecutándose.

7. Pausar y reanudar
--------------------

Al pausar mostrar:

- Continuar con la misma actividad.
- Continuar con otra actividad.
- Finalizar.

Continuar con la misma actividad conserva la clasificación anterior. Continuar
con otra actividad crea un nuevo segmento interno. El término “segmento” no se
muestra al usuario.

8. Finalizar una sesión
-----------------------

No mostrar un diálogo redundante de confirmación. Abrir un resumen con:

- Hora de inicio.
- Hora de finalización.
- Duración total.
- Distribución por actividades.
- Tiempo sin clasificar.

Acciones:

- Ajustar distribución.
- Guardar sesión.

El resumen funciona como confirmación.

9. Distribución y edición temporal
----------------------------------

Debe existir un editor reutilizable que permita:

- Asignar y reasignar actividades.
- Dividir un periodo.
- Corregir rangos.
- Mantener periodos sin clasificar cuando el flujo lo permita.
- Validar huecos, límites, pausas y solapamientos.

El mismo editor se usa desde:

- Resumen de finalización.
- Registro retrospectivo cuando corresponda al diseño vigente.
- Edición desde historial.
- Recuperación/corrección de sesión abandonada.
- Completar una sesión pendiente.

10. Sesiones sin clasificar
---------------------------

- Se permite guardar una sesión total o parcialmente sin actividad.
- Es preferible conservar el intervalo temporal a perder el registro.
- Home e Historial pueden mostrar “Completar” y la duración pendiente.
- El tiempo sin clasificar es tiempo activo no cubierto por segmentos.
- Las pausas no forman parte del tiempo que requiere clasificación.

11. Registrar actividad pasada
------------------------------

La opción aparece en Home con jerarquía secundaria.

Datos:

- Contexto docente.
- Fecha y zona horaria.
- Hora inicial.
- Hora final o duración según el flujo vigente.
- Actividad o distribución.

El modo de captura se conserva como `RETROSPECTIVE`. No confundir registro
retrospectivo con edición de una sesión existente.

El flujo actualmente documentado en `navigation-and-states.txt` construye un
bloque continuo y clasificado: el final de una actividad determina el inicio de
la siguiente y solo la última es editable. Si se decide volver a permitir tiempo
sin clasificar en este flujo, debe actualizarse primero la decisión documental y
las invariantes.

12. Historial
-------------

Mostrar sesiones agrupadas temporalmente con:

- Fecha.
- Inicio y fin.
- Duración.
- Actividades principales.
- Tiempo sin clasificar.
- Estado discreto de sincronización cuando sea necesario.

Una sesión pendiente puede mostrar “Completar”. No implementar filtros avanzados
sin solicitud explícita.

13. Detalle de sesión
---------------------

Mostrar fecha, inicio, fin, duración, distribución y actividades. Una sesión
finalizada puede editarse para:

- Cambiar inicio y fin.
- Cambiar distribución.
- Dividir periodos.
- Reasignar actividades.

Las modificaciones respetan todas las invariantes temporales.

14. Solapamientos
-----------------

- Detectar conflictos al registrar actividad pasada o modificar horarios.
- Comprobar datos locales y remotos cuando haya conexión.
- No resolver conflictos silenciosamente.
- Informar el periodo existente y permitir revisar o cancelar.
- Si no puede consultarse backend, no afirmar que no existen conflictos remotos.

15. Sesiones abandonadas
------------------------

Al recuperar estado, comprobar sesiones abiertas que puedan haber quedado así
por cierre de la app, terminación del proceso, apagado o descuido.

Opciones:

- Continuar.
- Finalizar y corregir la hora real.
- Descartar según el estado de sincronización y las reglas del dominio.

Si una sesión nunca fue sincronizada puede eliminarse localmente con sus eventos
pendientes. Si ya fue sincronizada debe generarse la cancelación prevista por el
contrato; no borrar silenciosamente el registro remoto.

16. Selector de actividades
----------------------------

Componente reutilizable con:

- Búsqueda.
- Actividades recientes.
- Listado completo/paginado.
- Acción “Sugerir una actividad”.

Se abre desde inicio, sesión activa, sesión pausada y editor temporal.

17. Sugerir actividades
-----------------------

Formulario:

- Contexto docente.
- Categoría.
- Nombre propuesto.
- Descripción propuesta opcional.

Estados: PENDING, APPROVED, REJECTED y CANCELLED cuando el backend lo entregue.
Una sugerencia no se convierte automáticamente en actividad disponible.

18. Perfil
----------

Puede mostrar:

- Nombre y correo obtenidos del JWT o backend.
- Información institucional/académica.
- Estado del onboarding.
- Estado de sincronización.
- Configuración contextual de HealthKit.
- Cerrar sesión.

Perfil y onboarding permanecen separados.

19. Pendientes
--------------

Home muestra la sección solo cuando existe al menos uno:

- Tiempo sin clasificar.
- Sesión abierta que requiere recuperación.
- Onboarding pendiente.
- Datos pendientes de sincronizar cuando sea relevante para el usuario.

No crear una pestaña o pantalla independiente sin solicitud.

20. Offline y sincronización
----------------------------

- El tracking continúa sin conexión.
- La interfaz no muestra errores HTTP técnicos.
- Mostrar estados discretos: pendiente, sincronizando, sincronizado o requiere
  revisión.
- Cada cambio crea primero estado local y evento persistente.
- `event_id`, `session_id`, `segment_id`, `device_id`, `sequence_number` y
  `occurred_at` no cambian al reintentar.
- Solo eventos incluidos en `accepted` o `ignored` pasan a sincronizados.
- Los rechazos funcionales pasan a error/revisión; los fallos recuperables
  permanecen pendientes.
- BGTaskScheduler es oportunista. Sincronizar también al abrir la app, recuperar
  conectividad y crear cambios locales.

21. HealthKit y wearables
-------------------------

La integración iOS usa HealthKit y está separada del modelo ActivitySession.

- Solicitar permisos solo desde la funcionalidad correspondiente en Perfil.
- Solicitar únicamente lectura de heart rate y steps para el alcance actual.
- No añadir escritura sin una decisión explícita.
- HealthKit puede entregar heart rate como muestras individuales.
- StepCount contiene `startDate`, `endDate` y `count`; conservar el intervalo
  fuente. No inventar el minuto de cada paso ni distribuir conteos artificialmente.
- Usar `HKAnchoredObjectQuery` para incrementales y un anchor independiente por
  tipo y usuario.
- Persistir operaciones antes de confirmar el anchor.
- `HKObserverQuery` y background delivery no garantizan una frecuencia exacta.
- No afirmar que un permiso de lectura fue rechazado: HealthKit oculta esa
  información por privacidad y puede devolver cero resultados.
- No enviar datos al endpoint actual hasta resolver la incompatibilidad entre
  HealthKit y los campos específicos de Health Connect descrita en
  `iosProject/instructionsIos.txt`.
- No correlacionar datos de salud con sesiones docentes sin una decisión de
  producto, privacidad y backend explícita.

22. Notas de sesión
-------------------

No incorporar notas de sesión:

- Sin nota general en ActivitySession.
- Sin nota por segmento.
- Sin campos de notas en UI.

No utilizar el campo legado opcional del contrato para introducir esta función.

23. Principios UX
-----------------

1. Capturar tiempo primero; clasificar después cuando sea necesario.
2. Actividad opcional al iniciar.
3. No exponer conceptos técnicos del dominio.
4. Reducir confirmaciones y pasos innecesarios.
5. Permitir correcciones posteriores.
6. Permitir sesiones parcial o totalmente sin clasificar.
7. Reutilizar el editor temporal.
8. Home prioriza la sesión actual.
9. Funciones poco frecuentes quedan en segundo nivel.
10. No incorporar dashboards de productividad en esta versión.
11. El cronómetro no es fuente de verdad.
12. No resolver automáticamente conflictos temporales.
13. Respetar patrones nativos de iOS sin alterar el flujo funcional acordado.
14. Soportar accesibilidad y tamaños dinámicos desde el inicio.

24. Escenarios que deben cubrirse
---------------------------------

1. Login.
2. Onboarding.
3. Home sin sesión.
4. Home con sesión activa.
5. Selector de actividad.
6. Sesión activa y cronómetro.
7. Sesión pausada.
8. Reanudar con la misma actividad.
9. Reanudar cambiando actividad.
10. Finalizar y resumen.
11. Distribuir/editar tiempo.
12. Registrar actividad pasada.
13. Historial.
14. Detalle/corrección.
15. Sesión abandonada/recuperación.
16. Sugerir actividad.
17. Perfil.
18. Offline/sincronización.
19. Configuración y sincronización de HealthKit.

No corresponden necesariamente a 19 Views independientes. Varios son estados de
una misma pantalla o componentes reutilizables.

25. Modelo conceptual
---------------------

Los caminos de registro en vivo, retrospectivo, recuperación y corrección
producen el mismo modelo:

- `ActivitySession`: intervalo global de trabajo.
- `ActivitySegment`: distribución clasificada dentro del intervalo.
- `ActivityDefinition`: catálogo controlado.
- `SessionPause`: intervalo excluido del tiempo activo.
- `PendingEvent`: evento inmutable de la outbox.

Una sesión puede existir sin segmentos o con intervalos no cubiertos. No crear
segmentos con actividad nula: la ausencia de cobertura representa tiempo sin
clasificar.

26. Validaciones obligatorias
-----------------------------

Después de modificar código, ejecutar según el alcance:

1. Compilación del target:

       xcodebuild -project <Proyecto>.xcodeproj \
         -scheme <Scheme> \
         -destination 'platform=iOS Simulator,name=<Simulador>' build

2. Pruebas unitarias y UI afectadas:

       xcodebuild -project <Proyecto>.xcodeproj \
         -scheme <Scheme> \
         -destination 'platform=iOS Simulator,name=<Simulador>' test

3. SwiftFormat/SwiftLint solo si ya forman parte del proyecto. No introducirlos
   como cambio incidental.
4. Validar Assets.xcassets, Info.plist, entitlements y xcconfig cuando cambien.
5. Para HealthKit, ejecutar pruebas en dispositivo físico; el simulador no
   representa todas las fuentes ni el background delivery real.
6. Verificar modo claro/oscuro, Dynamic Type y VoiceOver para cambios visuales.
7. Informar comandos ejecutados, resultado y cualquier validación omitida.

27. Contratos y conexiones
--------------------------

- No fijar hosts locales directamente en código Swift.
- Cargar `AUTH_BASE_URL`, `FORMS_BASE_URL`, `TRACKING_BASE_URL` y
  `WEARABLE_BASE_URL` desde xcconfig/Info.plist por ambiente.
- Las URLs de producción permanecen pendientes en `connections.txt`; no inventar
  dominios ni usar placeholders como si fueran desplegables.
- Producción debe usar HTTPS.
- Las excepciones ATS para HTTP deben limitarse a Debug y al host necesario.
- El formulario de onboarding usa el identificador documentado en
  `connections.txt`; la versión se toma de la respuesta `last_version`.
- `teacher_id` no se envía en los batches; el backend lo obtiene del claim `sub`.

28. Privacidad, seguridad y App Store
-------------------------------------

- Declarar en Info.plist una explicación concreta para lectura de HealthKit.
- No añadir `NSHealthUpdateUsageDescription` mientras no se escriban datos.
- Completar Privacy Nutrition Labels de App Store Connect conforme al uso real.
- Preparar una política de privacidad accesible desde la app si se sincronizan
  datos de salud.
- Solicitar el mínimo de tipos HealthKit necesario.
- No usar datos de salud para publicidad ni decisiones no documentadas.
- AppIcon debe ser 1024×1024 y no tener canal alfa.
- No incluir secretos, tokens, IP privadas o archivos personales en el repositorio.

29. Prioridad de implementación iOS
-----------------------------------

1. Configuración por ambiente, Keychain, HTTPClient y refresh coordinado.
2. Login, restauración de sesión y onboarding.
3. SwiftData, repositorios y outbox de tracking.
4. Home y ciclo de sesión.
5. Catálogo, selector y contextos docentes.
6. Historial, detalle y editor temporal reutilizable.
7. Retrospectivo, recuperación y conflictos.
8. Sugerencias y Perfil.
9. Sincronización diferida.
10. HealthKit después de resolver su contrato backend.

Esta prioridad orienta la réplica inicial. No autoriza implementar fases no
solicitadas ni cambiar decisiones existentes.
