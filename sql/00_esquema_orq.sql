-- Esquema base del Agente Orquestador (AG-ORQ) · Sección 02
-- Ejecutar PRIMERO en el SQL Editor de Supabase, antes de 01_numeros_autorizados.sql y 02_datos_ejemplo.sql.

CREATE SCHEMA IF NOT EXISTS orq;

-- Secuencia para generar execution_id legibles (EXE-0001, EXE-0002, ...)
CREATE SEQUENCE IF NOT EXISTS orq.seq_execution_id START 1 INCREMENT 1;

-- 1. Catálogo de agentes especialistas (Sección 02)
CREATE TABLE IF NOT EXISTS orq.registro_agentes (
    agent_id         text PRIMARY KEY,
    nombre           text NOT NULL,
    endpoint_url     text,
    timeout_ms       integer NOT NULL DEFAULT 30000 CHECK (timeout_ms > 0),
    max_reintentos   integer NOT NULL DEFAULT 2 CHECK (max_reintentos >= 0),
    orden_paso       integer UNIQUE,
    estado           text NOT NULL DEFAULT 'inactivo'
                     CHECK (estado IN ('activo', 'inactivo', 'mantenimiento')),
    version          text NOT NULL DEFAULT '1.0.0',
    contract_version text NOT NULL DEFAULT '1.0',
    actualizado_en   timestamptz NOT NULL DEFAULT now()
);

-- 2. Registro maestro de ejecuciones
CREATE TABLE IF NOT EXISTS orq.ejecuciones (
    execution_id        text PRIMARY KEY,
    wa_message_id       text,
    remitente           text NOT NULL,
    solicitud_original  text NOT NULL,
    business_profile_id text NOT NULL DEFAULT 'BP-001',
    estado              text NOT NULL DEFAULT 'iniciada'
                        CHECK (estado IN (
                            'iniciada',
                            'en_proceso',
                            'esperando_aclaracion',
                            'rechazada_guardrail',
                            'escalada',
                            'fallida',
                            'publicada',
                            'completada'
                        )),
    error_code          text,
    error_message       text,
    creada_en           timestamptz NOT NULL DEFAULT now(),
    finalizada_en       timestamptz
);

-- 3. Control de idempotencia de mensajes entrantes (Prueba F9)
CREATE TABLE IF NOT EXISTS orq.mensajes_procesados (
    wa_message_id  text PRIMARY KEY,
    remitente      text NOT NULL,
    texto          text NOT NULL,
    recibido_en    timestamptz NOT NULL,
    execution_id   text REFERENCES orq.ejecuciones(execution_id),
    veces_recibido integer NOT NULL DEFAULT 1,
    registrado_en  timestamptz NOT NULL DEFAULT now()
);

-- 4. Registro de mensajes enviados por WhatsApp (WA-Salida)
CREATE TABLE IF NOT EXISTS orq.mensajes_salientes (
    id            bigserial PRIMARY KEY,
    execution_id  text REFERENCES orq.ejecuciones(execution_id),
    destinatario  text NOT NULL,
    tipo          text NOT NULL
                  CHECK (tipo IN (
                      'recibido',
                      'en_proceso',
                      'aclaracion',
                      'publicado',
                      'error',
                      'escalamiento',
                      'no_autorizado'
                  )),
    texto         text NOT NULL,
    wa_message_id text,
    enviado_en    timestamptz NOT NULL DEFAULT now()
);

-- 5. Traza paso a paso de cada ejecución (Sección 8 del proyecto)
CREATE TABLE IF NOT EXISTS orq.traza_pasos (
    id                  bigserial PRIMARY KEY,
    execution_id        text NOT NULL REFERENCES orq.ejecuciones(execution_id),
    paso                integer NOT NULL,
    iteration           integer NOT NULL DEFAULT 1,
    intento             integer NOT NULL DEFAULT 1,
    agent_id            text NOT NULL,
    agent_version       text,
    input_recibido      jsonb NOT NULL,
    input_hash          text NOT NULL,
    fuentes_consultadas jsonb NOT NULL DEFAULT '[]'::jsonb,
    output_generado     jsonb NOT NULL,
    warnings            jsonb NOT NULL DEFAULT '[]'::jsonb,
    estado              text NOT NULL
                        CHECK (estado IN ('completed', 'needs_info', 'rejected', 'failed')),
    error               text,
    agente_siguiente    text,
    iniciado_en         timestamptz NOT NULL DEFAULT now(),
    finalizado_en       timestamptz NOT NULL DEFAULT now(),
    UNIQUE (execution_id, paso, iteration, intento)
);

-- 6. Escalamientos a revisión humana (Prueba F5)
CREATE TABLE IF NOT EXISTS orq.escalamientos (
    id           bigserial PRIMARY KEY,
    execution_id text NOT NULL REFERENCES orq.ejecuciones(execution_id),
    motivo       text NOT NULL,
    hallazgos    jsonb NOT NULL DEFAULT '[]'::jsonb,
    notificado_a text NOT NULL,
    resuelto     boolean NOT NULL DEFAULT false,
    creado_en    timestamptz NOT NULL DEFAULT now()
);

-- Seguridad: tablas cerradas a la API pública de Supabase; n8n accede como dueño
ALTER TABLE orq.registro_agentes    ENABLE ROW LEVEL SECURITY;
ALTER TABLE orq.ejecuciones         ENABLE ROW LEVEL SECURITY;
ALTER TABLE orq.mensajes_procesados ENABLE ROW LEVEL SECURITY;
ALTER TABLE orq.mensajes_salientes  ENABLE ROW LEVEL SECURITY;
ALTER TABLE orq.traza_pasos         ENABLE ROW LEVEL SECURITY;
ALTER TABLE orq.escalamientos       ENABLE ROW LEVEL SECURITY;

-- Función de idempotencia (F9): registra el mensaje o detecta duplicado
CREATE OR REPLACE FUNCTION orq.fn_registrar_mensaje(
    p_wa_message_id text,
    p_remitente     text,
    p_texto         text,
    p_recibido_en   timestamptz
)
RETURNS TABLE (
    execution_id   text,
    es_duplicado   boolean,
    veces_recibido integer
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_exec_id text;
    v_veces   integer;
BEGIN
    SELECT mp.execution_id, mp.veces_recibido
      INTO v_exec_id, v_veces
      FROM orq.mensajes_procesados mp
     WHERE mp.wa_message_id = p_wa_message_id
     FOR UPDATE;

    IF FOUND THEN
        UPDATE orq.mensajes_procesados
           SET veces_recibido = orq.mensajes_procesados.veces_recibido + 1
         WHERE wa_message_id = p_wa_message_id
         RETURNING orq.mensajes_procesados.veces_recibido INTO v_veces;

        RETURN QUERY SELECT v_exec_id, true, v_veces;
        RETURN;
    END IF;

    v_exec_id := 'EXE-' || lpad(nextval('orq.seq_execution_id')::text, 4, '0');

    INSERT INTO orq.ejecuciones (
        execution_id, wa_message_id, remitente, solicitud_original, estado
    ) VALUES (
        v_exec_id, p_wa_message_id, p_remitente, p_texto, 'iniciada'
    );

    INSERT INTO orq.mensajes_procesados (
        wa_message_id, remitente, texto, recibido_en, execution_id, veces_recibido
    ) VALUES (
        p_wa_message_id, p_remitente, p_texto, COALESCE(p_recibido_en, now()), v_exec_id, 1
    );

    RETURN QUERY SELECT v_exec_id, false, 1;
END;
$$;

-- Función de auditoría: reconstruye toda la trazabilidad de una ejecución
CREATE OR REPLACE FUNCTION orq.fn_reconstruir_ejecucion(p_execution_id text)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $$
    SELECT jsonb_build_object(
        'ejecucion', (
            SELECT to_jsonb(e)
              FROM orq.ejecuciones e
             WHERE e.execution_id = p_execution_id
        ),
        'pasos', COALESCE((
            SELECT jsonb_agg(to_jsonb(t) ORDER BY t.iteration, t.paso, t.intento)
              FROM orq.traza_pasos t
             WHERE t.execution_id = p_execution_id
        ), '[]'::jsonb),
        'mensajes_salientes', COALESCE((
            SELECT jsonb_agg(to_jsonb(ms) ORDER BY ms.enviado_en, ms.id)
              FROM orq.mensajes_salientes ms
             WHERE ms.execution_id = p_execution_id
        ), '[]'::jsonb),
        'escalamientos', COALESCE((
            SELECT jsonb_agg(to_jsonb(es) ORDER BY es.creado_en)
              FROM orq.escalamientos es
             WHERE es.execution_id = p_execution_id
        ), '[]'::jsonb)
    );
$$;

-- Catálogo inicial de agentes especialistas de la Sección 02 (inactivos hasta integrar endpoints)
INSERT INTO orq.registro_agentes (agent_id, nombre, orden_paso, estado) VALUES
    ('AG-CTX', 'Agente de Contexto de Negocio',            1, 'inactivo'),
    ('AG-MEM', 'Agente de Memoria Editorial y Desempeño',  2, 'inactivo'),
    ('AG-EST', 'Agente Estratega de Contenido',            3, 'inactivo'),
    ('AG-BOR', 'Agente Creador de Borrador',               4, 'inactivo'),
    ('AG-COP', 'Agente Copywriter',                        5, 'inactivo'),
    ('AG-AUD', 'Agente Auditor',                           6, 'inactivo'),
    ('AG-PUB', 'Agente Publicador de Instagram',           7, 'inactivo')
ON CONFLICT (agent_id) DO NOTHING;