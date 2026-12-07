import QtQuick

// One workspace in the grid: the wallpaper scaled down to the cell and a
// border in Hyprland's active or inactive border color. The windows
// (SpacesWindow) and the bar strips are drawn in layers above every cell.
Item {
  id: cell

  required property var spaces
  required property int workspaceId
  required property real screenW
  required property real screenH
  required property real zoomScale
  // The overview is showing; while closed a cell holds no image.
  required property bool live
  required property bool selected

  // Hyprland draws borders outside the box, so the 8px gaps hold two 4px borders.
  Rectangle {
    x: -spaces.borderSize
    y: -spaces.borderSize
    width: parent.width + spaces.borderSize * 2
    height: parent.height + spaces.borderSize * 2
    color: "transparent"
    border.width: spaces.borderSize
    border.color: cell.selected ? spaces.activeBorder : spaces.inactiveBorder
  }

  Item {
    anchors.fill: parent
    clip: true

    Image {
      width: cell.screenW
      height: cell.screenH
      scale: cell.zoomScale
      transformOrigin: Item.TopLeft
      source: cell.live ? spaces.wallpaper : ""
      fillMode: Image.PreserveAspectCrop
      asynchronous: true
      // Every cell on a monitor shares one decode through the pixmap cache.
      sourceSize.width: cell.screenW
      sourceSize.height: cell.screenH
      smooth: true
      mipmap: true
    }
  }
}
