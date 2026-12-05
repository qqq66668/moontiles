///|
/// 索引声明判据必须只接受「恰好三列、普通列名、升序」的索引，
/// 不能把表达式索引当成 (z, x, y) 索引。
test "index declaration parser accepts only plain three-column indexes" {
  let columns : Array[String] = ["zoom_level", "tile_column", "tile_row"]
  assert_true(
    @sqlite.index_declares_columns(
      "CREATE INDEX tile_index ON tiles (zoom_level, tile_column, tile_row)", columns,
    ),
  )
  assert_true(
    @sqlite.index_declares_columns(
      "CREATE UNIQUE INDEX tile_index ON tiles (\"zoom_level\", `tile_column`, [tile_row])",
      columns,
    ),
  )
  assert_true(
    @sqlite.index_declares_columns(
      "CREATE INDEX tile_index ON tiles (zoom_level ASC, tile_column COLLATE NOCASE, tile_row)",
      columns,
    ),
  )
  assert_true(
    !@sqlite.index_declares_columns(
      "CREATE INDEX tile_index ON tiles (tile_row, tile_column, zoom_level)", columns,
    ),
  )
  assert_true(
    !@sqlite.index_declares_columns(
      "CREATE INDEX tile_index ON tiles (zoom_level, tile_column, tile_row, tile_data)",
      columns,
    ),
  )
  assert_true(
    !@sqlite.index_declares_columns(
      "CREATE INDEX tile_index ON tiles (zoom_level DESC, tile_column, tile_row)",
      columns,
    ),
  )
  assert_true(
    !@sqlite.index_declares_columns(
      "CREATE INDEX tile_index ON tiles (zoom_level, tile_column, tile_row) WHERE zoom_level > 0",
      columns,
    ),
  )
  assert_true(
    !@sqlite.index_declares_columns(
      "CREATE INDEX tile_index ON tiles (zoom_level + 1, tile_column, tile_row)",
      columns,
    ),
  )
  assert_true(
    !@sqlite.index_declares_columns(
      "CREATE INDEX tile_index ON tiles (zoom_level IS NULL, tile_column, tile_row)",
      columns,
    ),
  )
  assert_true(
    !@sqlite.index_declares_columns(
      "CREATE INDEX tile_index ON tiles (coalesce(zoom_level, 0), tile_column, tile_row)",
      columns,
    ),
  )
}
