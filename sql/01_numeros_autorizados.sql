-- Canal WhatsApp (AG-ORQ) · Lista de números autorizados
-- Complementa el esquema orq de Mirko. Ejecutar en el SQL Editor de Supabase.

CREATE TABLE IF NOT EXISTS orq.numeros_autorizados (
    numero      text PRIMARY KEY
                CHECK (numero ~ '^[0-9]{8,15}$'),   -- formato de WhatsApp: solo dígitos, con código de país, sin "+" ni 0 inicial
    nombre      text NOT NULL,
    rol         text NOT NULL DEFAULT 'equipo'
                CHECK (rol IN ('equipo', 'docente', 'revisor')),
    activo      boolean NOT NULL DEFAULT true,
    creado_en   timestamptz NOT NULL DEFAULT now()
);

COMMENT ON TABLE orq.numeros_autorizados IS
  'Lista blanca del canal WhatsApp. Se consulta antes de fn_registrar_mensaje.';

-- Cerrada para la API pública de Supabase; n8n entra como dueño de la tabla.
ALTER TABLE orq.numeros_autorizados ENABLE ROW LEVEL SECURITY;

-- Devuelve true si el número puede enviar solicitudes
CREATE OR REPLACE FUNCTION orq.fn_numero_autorizado(p_numero text)
RETURNS boolean
LANGUAGE sql
STABLE
AS $$
    SELECT EXISTS (
        SELECT 1 FROM orq.numeros_autorizados
         WHERE numero = regexp_replace(p_numero, '[^0-9]', '', 'g')
           AND activo
    );
$$;
