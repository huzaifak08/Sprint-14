# Puts a picture of the whole screen in the log.
function Save-Picture($name) {
  Add-Type -AssemblyName System.Windows.Forms, System.Drawing
  $screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $picture = New-Object System.Drawing.Bitmap $screen.Width, $screen.Height
  [System.Drawing.Graphics]::FromImage($picture).CopyFromScreen(0, 0, 0, 0, $picture.Size)
  $small = New-Object System.Drawing.Bitmap $picture, 1024, ([int](1024 * $screen.Height / $screen.Width))
  $small.Save("$pwd\build\$name.jpg", [System.Drawing.Imaging.ImageFormat]::Jpeg)
  "PICTURE $name " + [Convert]::ToBase64String([IO.File]::ReadAllBytes("$pwd\build\$name.jpg"))
}
