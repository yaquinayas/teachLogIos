# Esquema local equivalente para SwiftData

Fuente: entidades Room versión 10 del proyecto Android.

## Modelos principales

- `SessionRecord`: id UUID único, teacherId, captureMode, state, startedAt,
  endedAt opcional, version opcional, teachingContextId y snapshot opcional de
  periodo/curso/grupo.
- `ActivitySegmentRecord`: id UUID, sessionId, activityDefinitionId,
  activityName opcional, startedAt y endedAt opcional. Cascada al borrar sesión.
- `SessionPauseRecord`: clave lógica sessionId + startedAt, endedAt opcional.
- `PendingEventRecord`: id UUID, teacherId, sessionId, deviceId,
  sequenceNumber Int64, occurredAt, eventType, payloadData JSON, batchId,
  syncState, attemptCount, lastAttemptAt y lastError.
- `DeviceStateRecord`: singleton con deviceId y nextSequenceNumber Int64.
- `TeachingContextRecord`: clave teacherId + id, datos de periodo/curso/grupo y
  cachedAt.
- `ActivityDefinitionRecord`: clave teacherId + teachingContextId + id; código,
  nombre, descripción, active, updatedAt, cachedAt, lastUsedAt y taxonomías.

## Edición y retrospectivo

- `SessionEditDraftRecord`: sessionId, teacherId, rango, status DRAFT/PREPARED,
  batchId, lastError y updatedAt.
- `DraftActivityPeriodRecord`: id, sessionId, actividad opcional y rango.
- `RetrospectiveDraftRecord`: id, teacherId, teachingContextId, zoneId, rango,
  status DRAFT/PREPARED, batchId, lastError y updatedAt.
- `RetrospectivePeriodRecord`: id, draftId, actividad opcional y rango.

## Salud

- `HealthOutboxRecord`: id, teacherId, dataType, operation, sourceRecordId,
  payloadData opcional, pendingAnchorData opcional, syncState, attemptCount,
  createdAt, lastAttemptAt y lastError.
- `HealthSyncStateRecord`: clave teacherId + dataType, confirmedAnchorData,
  pendingAnchorData, initialSyncComplete, lastSuccessfulSyncAt y lastError.

## Índices/constraints que deben conservarse

- Sesión: teacherId + state; teacherId + startedAt.
- PendingEvent: sessionId; teacherId + syncState + sequenceNumber;
  deviceId + sequenceNumber único; batchId.
- Definición: teacherId + contextId + active + name; teacherId + contextId +
  lastUsedAt.
- HealthOutbox: teacherId + syncState + createdAt;
  teacherId + dataType + sourceRecordId + operation único; pending anchor.
- Drafts siempre aislados por teacherId.

SwiftData no soporta todas las claves compuestas e índices de Room de la misma
forma. Crear claves sintéticas deterministas cuando sea necesario y validar
unicidad dentro del actor/repositorio antes de insertar.
