--------------------------------------------------------------------
  -- CASO SBIF
  --------------------------------------------------------------------

VARIABLE P_ANIO_EJEC NUMBER;
EXEC :P_ANIO_EJEC := 2026;

  --------------------------------------------------------------------
  -- BLOQUE
  --------------------------------------------------------------------

SET SERVEROUTPUT ON;

DECLARE
  --------------------------------------------------------------------
  -- 1) PARÁMETRO: AÑO A PROCESAR (VARIABLE BIND)
  --------------------------------------------------------------------
  v_anio_objetivo NUMBER := :P_ANIO_EJEC;

  --------------------------------------------------------------------
  -- 2) VARRAY CON LOS TIPOS DE TRANSACCIÓN A CONSIDERAR
  --------------------------------------------------------------------
  TYPE t_tipos_trx IS VARRAY(2) OF VARCHAR2(50);
  v_tipos t_tipos_trx := t_tipos_trx(
    'Avance en Efectivo',
    'S per Avance en Efectivo'
  );

  --------------------------------------------------------------------
  -- 3) TRAMOS DE APORTE DEFINIDOS EN PL/SQL (SIMULAN TABLA APORTE_SBIF)
  --------------------------------------------------------------------
  TYPE t_num_tab IS TABLE OF NUMBER INDEX BY PLS_INTEGER;

  v_rango_min   t_num_tab;
  v_rango_max   t_num_tab;
  v_porcentaje  t_num_tab;

  --------------------------------------------------------------------
  -- 4) REGISTRO PARA DETALLE
  --------------------------------------------------------------------
  TYPE reg_detalle IS RECORD (
    numrun            CLIENTE.NUMRUN%TYPE,
    dvrun             CLIENTE.DVRUN%TYPE,
    nro_tarjeta       TARJETA_CLIENTE.NRO_TARJETA%TYPE,
    nro_transaccion   TRANSACCION_TARJETA_CLIENTE.NRO_TRANSACCION%TYPE,
    fecha_transaccion TRANSACCION_TARJETA_CLIENTE.FECHA_TRANSACCION%TYPE,
    tipo_transaccion  TIPO_TRANSACCION_TARJETA.NOMBRE_TPTRAN_TARJETA%TYPE,
    monto_transaccion TRANSACCION_TARJETA_CLIENTE.MONTO_TOTAL_TRANSACCION%TYPE,
    aporte_sbif       DETALLE_APORTE_SBIF.APORTE_SBIF%TYPE
  );

  v_det reg_detalle;

  --------------------------------------------------------------------
  -- 5) REGISTRO PARA RESUMEN
  --------------------------------------------------------------------
  TYPE reg_resumen IS RECORD (
    mes_anno                  RESUMEN_APORTE_SBIF.MES_ANNO%TYPE,
    tipo_transaccion          RESUMEN_APORTE_SBIF.TIPO_TRANSACCION%TYPE,
    monto_total_transacciones RESUMEN_APORTE_SBIF.MONTO_TOTAL_TRANSACCIONES%TYPE,
    aporte_total_abif         RESUMEN_APORTE_SBIF.APORTE_TOTAL_ABIF%TYPE
  );

  v_res reg_resumen;

  --------------------------------------------------------------------
  -- 6) VARIABLES AUXILIARES
  --------------------------------------------------------------------
  v_aporte          NUMBER := 0;
  v_total_registros NUMBER := 0;
  v_contador_proc   NUMBER := 0;
  v_valida_tipos    NUMBER := 0;

  --------------------------------------------------------------------
  -- 7) CURSOR EXPLÍCITO DETALLE (CON PARÁMETRO: AÑO)
  --------------------------------------------------------------------
  CURSOR c_detalle (p_anio NUMBER) IS
    SELECT
      c.NUMRUN,
      c.DVRUN,
      tc.NRO_TARJETA,
      tr.NRO_TRANSACCION,
      tr.FECHA_TRANSACCION,
      tt.NOMBRE_TPTRAN_TARJETA AS tipo_transaccion,
      tr.MONTO_TOTAL_TRANSACCION
    FROM TRANSACCION_TARJETA_CLIENTE tr
    JOIN TARJETA_CLIENTE tc
      ON tc.NRO_TARJETA = tr.NRO_TARJETA
    JOIN CLIENTE c
      ON c.NUMRUN = tc.NUMRUN
    JOIN TIPO_TRANSACCION_TARJETA tt
      ON tt.COD_TPTRAN_TARJETA = tr.COD_TPTRAN_TARJETA
    WHERE EXTRACT(YEAR FROM tr.FECHA_TRANSACCION) = p_anio
      AND tt.NOMBRE_TPTRAN_TARJETA IN (v_tipos(1), v_tipos(2))
    ORDER BY tr.FECHA_TRANSACCION, c.NUMRUN;

  --------------------------------------------------------------------
  -- 8) CURSOR EXPLÍCITO RESUMEN (SIN PARÁMETRO)
  --------------------------------------------------------------------
  CURSOR c_resumen IS
    SELECT
      TO_CHAR(FECHA_TRANSACCION, 'MMYYYY') AS mes_anno,
      TIPO_TRANSACCION,
      SUM(MONTO_TRANSACCION) AS monto_total,
      SUM(APORTE_SBIF)       AS aporte_total
    FROM DETALLE_APORTE_SBIF
    WHERE EXTRACT(YEAR FROM FECHA_TRANSACCION) = v_anio_objetivo
    GROUP BY TO_CHAR(FECHA_TRANSACCION, 'MMYYYY'), TIPO_TRANSACCION
    ORDER BY TO_CHAR(FECHA_TRANSACCION, 'MMYYYY'), TIPO_TRANSACCION;

  --------------------------------------------------------------------
  -- 9) EXCEPCIONES
  --------------------------------------------------------------------
  -- No predefinida: error al truncar tabla (ORA-00942)
  e_truncate_error EXCEPTION;
  PRAGMA EXCEPTION_INIT(e_truncate_error, -942);

  -- Definida por el usuario: sin datos para el año
  e_sin_datos_anio EXCEPTION;

BEGIN
  --------------------------------------------------------------------
  -- 10) DEFINIR TRAMOS DE APORTE
  --------------------------------------------------------------------
  v_rango_min(1)  := 0;       v_rango_max(1)  := 300000;   v_porcentaje(1) := 0.02;
  v_rango_min(2)  := 300001;  v_rango_max(2)  := 600000;   v_porcentaje(2) := 0.03;
  v_rango_min(3)  := 600001;  v_rango_max(3)  := 900000;   v_porcentaje(3) := 0.04;
  v_rango_min(4)  := 900001;  v_rango_max(4)  := 999999999;v_porcentaje(4) := 0.05;

  --------------------------------------------------------------------
  -- 11) VALIDAR QUE EXISTAN LOS TIPOS DEL VARRAY
  --------------------------------------------------------------------
  SELECT COUNT(*)
  INTO v_valida_tipos
  FROM TIPO_TRANSACCION_TARJETA
  WHERE NOMBRE_TPTRAN_TARJETA IN (v_tipos(1), v_tipos(2));

  IF v_valida_tipos < v_tipos.COUNT THEN
    RAISE NO_DATA_FOUND;
  END IF;

  --------------------------------------------------------------------
  -- 12) CONTAR REGISTROS A PROCESAR
  --------------------------------------------------------------------
  SELECT COUNT(*)
  INTO v_total_registros
  FROM TRANSACCION_TARJETA_CLIENTE tr
  JOIN TIPO_TRANSACCION_TARJETA tt
    ON tt.COD_TPTRAN_TARJETA = tr.COD_TPTRAN_TARJETA
  WHERE EXTRACT(YEAR FROM tr.FECHA_TRANSACCION) = v_anio_objetivo
    AND tt.NOMBRE_TPTRAN_TARJETA IN (v_tipos(1), v_tipos(2));

  IF v_total_registros = 0 THEN
    RAISE e_sin_datos_anio;
  END IF;

  --------------------------------------------------------------------
  -- 13) TRUNCAR TABLAS DE SALIDA
  --------------------------------------------------------------------
  BEGIN
    EXECUTE IMMEDIATE 'TRUNCATE TABLE DETALLE_APORTE_SBIF';
    EXECUTE IMMEDIATE 'TRUNCATE TABLE RESUMEN_APORTE_SBIF';
  EXCEPTION
    WHEN e_truncate_error THEN
      DBMS_OUTPUT.PUT_LINE('Advertencia: alguna tabla no existe al truncar.');
  END;

  --------------------------------------------------------------------
  -- 14) PROCESAR DETALLE
  --------------------------------------------------------------------
  FOR r IN c_detalle(v_anio_objetivo) LOOP
    v_det.numrun            := r.NUMRUN;
    v_det.dvrun             := r.DVRUN;
    v_det.nro_tarjeta       := r.NRO_TARJETA;
    v_det.nro_transaccion   := r.NRO_TRANSACCION;
    v_det.fecha_transaccion := r.FECHA_TRANSACCION;
    v_det.tipo_transaccion  := r.tipo_transaccion;
    v_det.monto_transaccion := r.MONTO_TOTAL_TRANSACCION;

    ------------------------------------------------------------------
    -- 14.1) CALCULAR APORTE SEGÚN TRAMO
    ------------------------------------------------------------------
    v_aporte := 0;

    FOR i IN v_rango_min.FIRST .. v_rango_min.LAST LOOP
      IF v_det.monto_transaccion BETWEEN v_rango_min(i) AND v_rango_max(i) THEN
        v_aporte := TRUNC(v_det.monto_transaccion * v_porcentaje(i));
        EXIT;
      END IF;
    END LOOP;

    v_det.aporte_sbif := v_aporte;

    ------------------------------------------------------------------
    -- 14.2) INSERTAR EN DETALLE_APORTE_SBIF
    ------------------------------------------------------------------
    INSERT INTO DETALLE_APORTE_SBIF (
      NUMRUN,
      DVRUN,
      NRO_TARJETA,
      NRO_TRANSACCION,
      FECHA_TRANSACCION,
      TIPO_TRANSACCION,
      MONTO_TRANSACCION,
      APORTE_SBIF
    ) VALUES (
      v_det.numrun,
      v_det.dvrun,
      v_det.nro_tarjeta,
      v_det.nro_transaccion,
      v_det.fecha_transaccion,
      v_det.tipo_transaccion,
      v_det.monto_transaccion,
      v_det.aporte_sbif
    );

    v_contador_proc := v_contador_proc + 1;
  END LOOP;

  --------------------------------------------------------------------
  -- 15) PROCESAR RESUMEN
  --------------------------------------------------------------------
  FOR r IN c_resumen LOOP
    v_res.mes_anno                  := r.mes_anno;
    v_res.tipo_transaccion          := r.TIPO_TRANSACCION;
    v_res.monto_total_transacciones := r.monto_total;
    v_res.aporte_total_abif         := r.aporte_total;

    INSERT INTO RESUMEN_APORTE_SBIF (
      MES_ANNO,
      TIPO_TRANSACCION,
      MONTO_TOTAL_TRANSACCIONES,
      APORTE_TOTAL_ABIF
    ) VALUES (
      v_res.mes_anno,
      v_res.tipo_transaccion,
      v_res.monto_total_transacciones,
      v_res.aporte_total_abif
    );
  END LOOP;

  --------------------------------------------------------------------
  -- 16) CONTROL DE ITERACIONES Y COMMIT
  --------------------------------------------------------------------
  IF v_contador_proc = v_total_registros THEN
    COMMIT;
    DBMS_OUTPUT.PUT_LINE('Proceso completado correctamente. Año: ' || v_anio_objetivo ||
                         ' | Registros procesados: ' || v_contador_proc);
  ELSE
    ROLLBACK;
    DBMS_OUTPUT.PUT_LINE('ERROR: No se procesaron todos los registros. ' ||
                         'Esperados: ' || v_total_registros ||
                         ' | Procesados: ' || v_contador_proc ||
                         '. Se revierte la transacción.');
  END IF;

EXCEPTION
  --------------------------------------------------------------------
  -- 17) EXCEPCIÓN DEFINIDA POR EL USUARIO
  --------------------------------------------------------------------
  WHEN e_sin_datos_anio THEN
    DBMS_OUTPUT.PUT_LINE('No existen avances ni súper avances para el año ' || v_anio_objetivo);

  --------------------------------------------------------------------
  -- 18) EXCEPCIÓN PREDEFINIDA
  --------------------------------------------------------------------
  WHEN NO_DATA_FOUND THEN
    DBMS_OUTPUT.PUT_LINE('Error: los tipos del VARRAY no existen en TIPO_TRANSACCION_TARJETA.');

  --------------------------------------------------------------------
  -- 19) OTRAS EXCEPCIONES
  --------------------------------------------------------------------
  WHEN OTHERS THEN
    ROLLBACK;
    DBMS_OUTPUT.PUT_LINE('Error inesperado: ' || SQLCODE || ' - ' || SQLERRM);

END;
/
  --------------------------------------------------------------------
  -- VERIFICACION
  --------------------------------------------------------------------

SELECT *
FROM DETALLE_APORTE_SBIF
ORDER BY FECHA_TRANSACCION, NUMRUN;

SELECT *
FROM RESUMEN_APORTE_SBIF
ORDER BY MES_ANNO, TIPO_TRANSACCION;