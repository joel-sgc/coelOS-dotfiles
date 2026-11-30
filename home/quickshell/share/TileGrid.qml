import QtQuick

// Four columns of device tiles. A ListModel kept in step with `ids`, so a
// device answering adds one tile without rebuilding (and re-animating) the rest.
Grid {
  id: grid
  property var ids: []
  signal menuRequested(Item tile)

  columns: 4
  rowSpacing: 4
  columnSpacing: Math.max(0, (width - 4 * 136) / 3)

  ListModel { id: rows }
  function sync() {
    for (let i = rows.count - 1; i >= 0; i--)
      if (ids.indexOf(rows.get(i).deviceId) < 0) rows.remove(i);
    ids.forEach((id, i) => {
      if (i < rows.count && rows.get(i).deviceId === id) return;
      for (let j = i + 1; j < rows.count; j++)
        if (rows.get(j).deviceId === id) { rows.move(j, i, 1); return; }
      rows.insert(i, { deviceId: id });
    });
  }
  onIdsChanged: sync()
  Component.onCompleted: sync()

  Repeater {
    model: rows
    DeviceTile {
      id: tile
      required deviceId
      onMenuRequested: grid.menuRequested(tile)
    }
  }
}
