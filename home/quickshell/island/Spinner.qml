import QtQuick
import ".."
import "../sysPanel/Phosphor.js" as Phosphor
import "Parts.js" as P

// A turning circle-notch (running job, running phase). Still without eye candy.
Item {
  id: spinner
  property color color: P.C.bl
  property int size: 13
  implicitWidth: size
  implicitHeight: size

  Text {
    anchors.centerIn: parent
    text: Phosphor.icon("circle-notch")
    font.family: "Phosphor"
    font.pixelSize: spinner.size
    color: spinner.color
    RotationAnimation on rotation {
      running: spinner.visible && !Globals.eyeCandyOff
      loops: Animation.Infinite
      from: 0
      to: 360
      duration: 1100
      onRunningChanged: if (!running) parent.rotation = 0
    }
  }
}
