# Contratos de modelos del cliente

## Separación por capas

El dominio es independiente de Room, Retrofit y Compose:

```text
DTO de red -> mapper -> dominio <- mapper <- entidad Room
                            |
                            +-> mapper -> modelo de presentación
```

Los DTO conservan el contrato HTTP, las entidades conservan el esquema local y
los modelos de presentación contienen exclusivamente información lista para
mostrar. Ninguno de esos tipos sustituye al modelo de dominio.

## Modelos de dominio

- `ActivitySession`: intervalo global, modo de captura, estado funcional,
  pausas y segmentos clasificados.
- `ActivitySegment`: intervalo asociado obligatoriamente a una actividad.
- `ActivityDefinition`: elemento del catálogo oficial.
- `PendingEvent`: evento inmutable de la outbox junto con su estado de envío.
- `ActivityEvent`: payload cerrado para cada tipo admitido por el backend.

`CaptureMode` admite `LIVE` y `RETROSPECTIVE`. Se establece en
`SessionStarted`, pertenece a la sesión y no puede modificarse posteriormente.

## Estados independientes

- Funcional: `STARTED`, `PAUSED`, `COMPLETED`, `CANCELLED`.
- Sincronización: `PENDING`, `SYNCING`, `SYNCED`, `ERROR`.
- Clasificación: `UNCLASSIFIED`, `PARTIALLY_CLASSIFIED`, `CLASSIFIED`.

El estado de clasificación se deriva y no se persiste como fuente de verdad.
El estado de sincronización de una sesión también se deriva del estado de sus
eventos locales.

## Distribución temporal

No existen segmentos sin actividad. El tiempo sin clasificar corresponde a
intervalos de trabajo activo no cubiertos por segmentos. Las pausas se excluyen
del tiempo que requiere clasificación.

Una sesión puede finalizar sin actividad. Después de registrar
`SessionCompleted`, si su clasificación es `UNCLASSIFIED` o
`PARTIALLY_CLASSIFIED`, presentación abre el editor temporal. Si el usuario
sale, la sesión permanece `COMPLETED` y puede mostrarse como pendiente en Home o
Historial.

## Invariantes

- El inicio de una sesión o intervalo es anterior a su final.
- Los segmentos están contenidos en el intervalo de la sesión.
- Los segmentos no se superponen entre sí ni con pausas.
- Todo segmento referencia una actividad; una sesión puede tener cero segmentos.
- `SessionStarted` es el primer evento cronológico de una sesión.
- `event_id`, `session_id`, `segment_id`, `device_id`, `sequence_number` y
  `occurred_at` se conservan en los reintentos.
- `sequence_number` es creciente y persistente por instalación.
- Estado funcional, clasificación y sincronización no se combinan en un único
  enum.

## Mapeo de almacenamiento

- UUID e instantes se almacenan con conversores explícitos.
- `SessionEntity`, `SessionPauseEntity` y `ActivitySegmentEntity` reconstruyen
  `ActivitySession`.
- La outbox almacena los campos comunes indexables y el payload necesario para
  reproducir exactamente el DTO original.
- Los valores desconocidos de enums producen un error de mapeo controlado; no se
  sustituyen silenciosamente.

El esquema Room y sus mappers se implementan en la fase de persistencia local.

## Mapeo de red

- Estados de respuesta: `Started`, `Paused`, `Completed`, `Cancelled` se mapean
  a los valores equivalentes del dominio.
- Fechas RFC 3339 se convierten a `Instant` y se envían preferiblemente en UTC.
- `capture_mode` se envía explícitamente solo con `SessionStarted`.
- `teacher_id` nunca forma parte del batch.
- `notes` se omite o se envía como `null`.
- Solo IDs incluidos en `accepted` o `ignored` pasan a `SYNCED`.
- Rechazos de dominio pasan a `ERROR`; fallos recuperables o IDs ausentes
  permanecen `PENDING`.

Los DTO y mappers Retrofit se implementan al integrar el servicio de tracking.

## Mapeo de presentación

Presentación recibe modelos específicos por pantalla, no DTO ni entidades:

- `HomeUiState` combina estado funcional, clasificación y sincronización.
- `SessionSummaryUiModel` contiene fechas, duración y resumen de actividades.
- `TimeDistributionItemUiModel` representa actividad, pausa o tiempo sin
  clasificar sin exponer eventos ni segmentos al usuario.
- `SyncIndicatorUiModel` traduce el estado de sincronización a mensajes de UI.

Los textos, zonas horarias y formatos de duración pertenecen a presentación.
