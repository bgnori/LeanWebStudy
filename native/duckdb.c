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

static int dataset_type_tag(duckdb_type type) {
    switch (type) {
    case DUCKDB_TYPE_BOOLEAN: return 0;
    case DUCKDB_TYPE_INTEGER: return 1;
    case DUCKDB_TYPE_BIGINT: return 2;
    case DUCKDB_TYPE_VARCHAR: return 3;
    default: return -1;
    }
}

static lean_object *dataset_value_object(int tag, lean_object *value) {
    if (tag == 0) {
        lean_object *result = lean_alloc_ctor(0, 0, 1);
        lean_ctor_set_uint8(result, 0, lean_unbox(value));
        return result;
    }
    lean_object *result = lean_alloc_ctor((unsigned)tag, 1, 0);
    lean_ctor_set(result, 0, value);
    return result;
}

static lean_object *dataset_cell_value(void *data, idx_t row, int type_tag) {
    lean_object *value;
    if (type_tag == 0) {
        bool *values = data;
        value = lean_box(values[row] ? 1 : 0);
    } else if (type_tag == 1) {
        int32_t *values = data;
        value = lean_int64_to_int(values[row]);
    } else if (type_tag == 2) {
        int64_t *values = data;
        value = lean_int64_to_int(values[row]);
    } else {
        duckdb_string_t *values = data;
        uint32_t size = duckdb_string_t_length(values[row]);
        const char *text = duckdb_string_t_data(&values[row]);
        if (!text && size != 0) return NULL;
        value = lean_mk_string_from_bytes(text ? text : "", (size_t)size);
    }
    return dataset_value_object(type_tag, value);
}

static duckdb_state bind_dataset_parameter(duckdb_prepared_statement statement,
                                           idx_t index,
                                           lean_object *parameter) {
    if (lean_obj_tag(parameter) == 0)
        return duckdb_bind_null(statement, index);
    if (lean_obj_tag(parameter) != 1)
        return DuckDBError;

    lean_object *value = lean_ctor_get(parameter, 0);
    switch (lean_obj_tag(value)) {
    case 0:
        return duckdb_bind_boolean(statement, index,
            lean_ctor_get_uint8(value, 0) != 0);
    case 1:
        return duckdb_bind_int32(statement, index,
            (int32_t)lean_int64_of_int(lean_ctor_get(value, 0)));
    case 2:
        return duckdb_bind_int64(statement, index,
            (int64_t)lean_int64_of_int(lean_ctor_get(value, 0)));
    case 3: {
        lean_object *text = lean_ctor_get(value, 0);
        size_t size = lean_string_size(text) - 1;
        return duckdb_bind_varchar_length(statement, index,
            lean_string_cstr(text), (idx_t)size);
    }
    default:
        return DuckDBError;
    }
}

LEAN_EXPORT lean_obj_res leanwebstudy_duckdb_dataset_execute(
    b_lean_obj_arg connection, b_lean_obj_arg sql,
    b_lean_obj_arg params) {
    bridge_connection *bridge = lean_get_external_data(connection);
    size_t sql_size = lean_string_size(sql) - 1;
    if (strlen(lean_string_cstr(sql)) != sql_size)
        return fail("DuckDB Dataset SQL must contain no NUL bytes");

    duckdb_prepared_statement statement = NULL;
    if (duckdb_prepare(bridge->connection, lean_string_cstr(sql), &statement) !=
            DuckDBSuccess) {
        const char *message = duckdb_prepare_error(statement);
        return statement_error(statement, NULL,
            message ? message : "Could not prepare DuckDB Dataset query");
    }
    size_t param_count = lean_array_size(params);
    if (param_count != (size_t)duckdb_nparams(statement))
        return statement_error(statement, NULL,
            "DuckDB Dataset parameter count mismatch");
    for (size_t index = 0; index < param_count; ++index) {
        lean_object *parameter = lean_array_get_core(params, index);
        if (bind_dataset_parameter(statement, (idx_t)index + 1, parameter) !=
                DuckDBSuccess)
            return statement_error(statement, NULL,
                "Could not bind DuckDB Dataset parameter");
    }
    duckdb_result result;
    if (duckdb_execute_prepared(statement, &result) != DuckDBSuccess) {
        const char *message = duckdb_result_error(&result);
        lean_object *error = fail(
            message ? message : "DuckDB Dataset query failed");
        duckdb_destroy_result(&result);
        duckdb_destroy_prepare(&statement);
        return error;
    }

    idx_t column_count = duckdb_column_count(&result);
    int *type_tags = calloc((size_t)column_count, sizeof(int));
    if (column_count != 0 && !type_tags) {
        duckdb_destroy_result(&result);
        return statement_error(statement, NULL,
            "Could not allocate DuckDB Dataset column metadata");
    }

    lean_object *columns = lean_mk_empty_array();
    for (idx_t column = 0; column < column_count; ++column) {
        int type_tag = dataset_type_tag(duckdb_column_type(&result, column));
        if (type_tag < 0) {
            free(type_tags);
            lean_dec(columns);
            duckdb_destroy_result(&result);
            return statement_error(statement, NULL,
                "Unsupported DuckDB Dataset type: expected BOOLEAN, INTEGER, "
                "BIGINT, or VARCHAR");
        }
        type_tags[column] = type_tag;
        const char *name = duckdb_column_name(&result, column);
        if (!name) {
            free(type_tags);
            lean_dec(columns);
            duckdb_destroy_result(&result);
            return statement_error(statement, NULL,
                "Could not read DuckDB Dataset column name");
        }
        lean_object *column_info = lean_alloc_ctor(0, 1, 2);
        lean_ctor_set(column_info, 0, lean_mk_string(name));
        lean_ctor_set_uint8(column_info, sizeof(void *), (uint8_t)type_tag);
        /* DuckDB's C result metadata does not expose Parquet nullability. */
        lean_ctor_set_uint8(column_info, sizeof(void *) + 1, 1);
        columns = lean_array_push(columns, column_info);
    }

    lean_object *rows = lean_mk_empty_array();
    idx_t chunk_count = duckdb_result_chunk_count(result);
    for (idx_t chunk_index = 0; chunk_index < chunk_count; ++chunk_index) {
        duckdb_data_chunk chunk = duckdb_result_get_chunk(result, chunk_index);
        if (!chunk) {
            free(type_tags);
            lean_dec(rows);
            lean_dec(columns);
            duckdb_destroy_result(&result);
            return statement_error(statement, NULL,
                "Could not read DuckDB Dataset result chunk");
        }
        idx_t chunk_size = duckdb_data_chunk_get_size(chunk);
        void **column_data = calloc((size_t)column_count, sizeof(void *));
        uint64_t **validity = calloc((size_t)column_count, sizeof(uint64_t *));
        if (column_count != 0 && (!column_data || !validity)) {
            free(column_data);
            free(validity);
            duckdb_destroy_data_chunk(&chunk);
            free(type_tags);
            lean_dec(rows);
            lean_dec(columns);
            duckdb_destroy_result(&result);
            return statement_error(statement, NULL,
                "Could not allocate DuckDB Dataset result buffers");
        }
        for (idx_t column = 0; column < column_count; ++column) {
            duckdb_vector vector = duckdb_data_chunk_get_vector(chunk, column);
            column_data[column] = duckdb_vector_get_data(vector);
            validity[column] = duckdb_vector_get_validity(vector);
        }
        for (idx_t row_index = 0; row_index < chunk_size; ++row_index) {
            lean_object *row = lean_mk_empty_array();
            for (idx_t column = 0; column < column_count; ++column) {
                lean_object *cell;
                if (validity[column] &&
                    !duckdb_validity_row_is_valid(validity[column], row_index)) {
                    cell = lean_box(0);
                } else {
                    lean_object *typed = dataset_cell_value(
                        column_data[column], row_index, type_tags[column]);
                    if (!typed) {
                        free(column_data);
                        free(validity);
                        duckdb_destroy_data_chunk(&chunk);
                        free(type_tags);
                        lean_dec(row);
                        lean_dec(rows);
                        lean_dec(columns);
                        duckdb_destroy_result(&result);
                        return statement_error(statement, NULL,
                            "Could not read DuckDB Dataset VARCHAR value");
                    }
                    cell = lean_alloc_ctor(1, 1, 0);
                    lean_ctor_set(cell, 0, typed);
                }
                row = lean_array_push(row, cell);
            }
            rows = lean_array_push(rows, row);
        }
        free(column_data);
        free(validity);
        duckdb_destroy_data_chunk(&chunk);
    }

    free(type_tags);
    duckdb_destroy_result(&result);
    duckdb_destroy_prepare(&statement);
    lean_object *query_result = lean_alloc_ctor(0, 2, 0);
    lean_ctor_set(query_result, 0, columns);
    lean_ctor_set(query_result, 1, rows);
    return lean_io_result_mk_ok(query_result);
}
