param(
  [string]$Title    = "Antigravity ContextLock",
  [string]$Body     = "",
  [string]$TitleB64 = "",
  [string]$BodyB64  = "",
  [switch]$Long
)
$ErrorActionPreference = "SilentlyContinue"

if ($TitleB64) {
  $Title = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($TitleB64))
}
if ($BodyB64) {
  $Body = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($BodyB64))
}

try {
  [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
  [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] | Out-Null

  $tEsc = [System.Security.SecurityElement]::Escape($Title)
  $bEsc = [System.Security.SecurityElement]::Escape($Body)
  $durAttr = if ($Long) { ' duration="long"' } else { '' }

  $xmlStr = "<toast$durAttr><visual><binding template=`"ToastGeneric`"><text>$tEsc</text><text>$bEsc</text></binding></visual><audio src=`"ms-winsoundevent:Notification.Default`"/></toast>"
  $xml = New-Object Windows.Data.Xml.Dom.XmlDocument
  $xml.LoadXml($xmlStr)
  $toast = [Windows.UI.Notifications.ToastNotification]::new($xml)

  $appIds = @(
    "electron.app.Antigravity",
    "{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe"
  )
  foreach ($appId in $appIds) {
    try {
      $notifier = [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($appId)
      $notifier.Show($toast)
      break
    } catch {}
  }
} catch {}
