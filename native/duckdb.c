#include <lean/lean.h>
#include <duckdb.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    duckdb_database database;
    duckdb_connection connection;
} bridge_connection;

static void finalize_connection(void *data) {
    bridge_connection *bridge = data;
    duckdb_disconnect(&bridge->connection);
    duckdb_close(&bridge->database);
    free(bridge);
}

static void foreach_connection(void *data, b_lean_obj_arg visitor) {
    (void)data;
    (void)visitor;
}

static lean_external_class *connection_class;
static pthread_once_t connection_class_once = PTHREAD_ONCE_INIT;

static void initialize_connection_class(void) {
    connection_class =
        lean_register_external_class(finalize_connection, foreach_connection);
}

static lean_obj_res fail(const char *message) {
    return lean_io_result_mk_error(lean_mk_io_user_error(lean_mk_string(message)));
}

LEAN_EXPORT lean_obj_res leanwebstudy_duckdb_open_memory(void) {
    if (pthread_once(&connection_class_once, initialize_connection_class) != 0)
        return fail("Could not initialize DuckDB connection class");
    bridge_connection *bridge = calloc(1, sizeof(bridge_connection));
    if (!bridge)
        return fail("Could not allocate DuckDB connection");
    if (duckdb_open(NULL, &bridge->database) != DuckDBSuccess) {
        free(bridge);
        return fail("Could not open in-memory DuckDB database");
    }
    if (duckdb_connect(bridge->database, &bridge->connection) != DuckDBSuccess) {
        duckdb_close(&bridge->database);
        free(bridge);
        return fail("Could not connect to in-memory DuckDB database");
    }
    return lean_io_result_mk_ok(lean_alloc_external(connection_class, bridge));
}

static lean_obj_res statement_error(duckdb_prepared_statement statement,
                                    lean_obj_arg rows, const char *message) {
    lean_object *error = fail(message);
    duckdb_destroy_prepare(&statement);
    if (rows) lean_dec(rows);
    return error;
}

LEAN_EXPORT lean_obj_res leanwebstudy_duckdb_execute(
    b_lean_obj_arg connection, b_lean_obj_arg sql, b_lean_obj_arg params) {
    bridge_connection *bridge = lean_get_external_data(connection);
    size_t sql_size = lean_string_size(sql) - 1;
    if (strlen(lean_string_cstr(sql)) != sql_size)
        return fail("SQL must contain no NUL bytes");
    duckdb_prepared_statement statement = NULL;
    if (duckdb_prepare(bridge->connection, lean_string_cstr(sql), &statement) !=
            DuckDBSuccess) {
        const char *message = duckdb_prepare_error(statement);
        return statement_error(statement, NULL,
            message ? message : "Could not prepare DuckDB statement");
    }
    size_t count = lean_array_size(params);
    if (count != (size_t)duckdb_nparams(statement))
        return statement_error(statement, NULL, "SQL parameter count mismatch");
    for (size_t i = 0; i < count; ++i) {
        lean_object *param = lean_array_get_core(params, i);
        lean_object *value = lean_ctor_get(param, 0);
        duckdb_state state;
        if (lean_obj_tag(param) == 0) {
            size_t size = lean_string_size(value) - 1;
            state = duckdb_bind_varchar_length(statement, i + 1,
                                               lean_string_cstr(value), size);
        } else {
            state = duckdb_bind_int64(statement, i + 1,
                                      (int64_t)lean_int64_of_int(value));
        }
        if (state != DuckDBSuccess)
            return statement_error(statement, NULL,
                                   "Could not bind DuckDB statement parameter");
    }
    duckdb_result result;
    if (duckdb_execute_prepared(statement, &result) != DuckDBSuccess) {
        const char *message = duckdb_result_error(&result);
        lean_object *error = fail(
            message ? message : "DuckDB statement execution failed");
        duckdb_destroy_result(&result);
        duckdb_destroy_prepare(&statement);
        return error;
    }
    lean_object *rows = lean_mk_empty_array();
    idx_t row_count = duckdb_row_count(&result);
    idx_t column_count = duckdb_column_count(&result);
    for (idx_t row_index = 0; row_index < row_count; ++row_index) {
        lean_object *row = lean_mk_empty_array();
        for (idx_t column = 0; column < column_count; ++column) {
            lean_object *value;
            unsigned tag;
            duckdb_type type = duckdb_column_type(&result, column);
            if (duckdb_value_is_null(&result, column, row_index)) {
                lean_dec(row);
                lean_dec(rows);
                duckdb_destroy_result(&result);
                return statement_error(statement, NULL,
                    "NULL DuckDB result values are not supported");
            }
            if (type == DUCKDB_TYPE_TINYINT || type == DUCKDB_TYPE_SMALLINT ||
                    type == DUCKDB_TYPE_INTEGER || type == DUCKDB_TYPE_BIGINT) {
                tag = 1;
                value = lean_int64_to_int(
                    duckdb_value_int64(&result, column, row_index));
            } else if (type == DUCKDB_TYPE_VARCHAR) {
                char *text = duckdb_value_varchar(&result, column, row_index);
                if (!text) {
                    lean_dec(row);
                    lean_dec(rows);
                    duckdb_destroy_result(&result);
                    return statement_error(statement, NULL,
                        "Could not read DuckDB VARCHAR result value");
                }
                tag = 0;
                value = lean_mk_string(text);
                duckdb_free(text);
            } else {
                lean_dec(row);
                lean_dec(rows);
                duckdb_destroy_result(&result);
                return statement_error(statement, NULL,
                    "Unsupported DuckDB result type: "
                    "only integer types and VARCHAR are supported");
            }
            lean_object *cell = lean_alloc_ctor(tag, 1, 0);
            lean_ctor_set(cell, 0, value);
            row = lean_array_push(row, cell);
        }
        rows = lean_array_push(rows, row);
    }
    duckdb_destroy_result(&result);
    duckdb_destroy_prepare(&statement);
    return lean_io_result_mk_ok(rows);
}
