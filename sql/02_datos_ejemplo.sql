-- Datos de ejemplo (números ficticios). Reemplazar por los reales SOLO en Supabase;
-- no subir números reales al repositorio.
INSERT INTO orq.numeros_autorizados (numero, nombre, rol) VALUES
  ('580000000001', 'Integrante de prueba', 'equipo'),
  ('580000000002', 'Docente (demo)',       'docente'),
  ('580000000003', 'Revisor humano',       'revisor')
ON CONFLICT (numero) DO NOTHING;
