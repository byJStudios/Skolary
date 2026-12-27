Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-SkolaryLegalSha256([byte[]]$Bytes) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

# The pin must come from the reviewed build manifest, not from the untrusted file.
function Read-SkolaryInstallerLegalBundle {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$ExpectedSha256)
    if ($ExpectedSha256 -cnotmatch '^[a-f0-9]{64}$') { throw 'Missing approved legal bundle pin.' }
    $item = Get-Item -LiteralPath $Path -ErrorAction Stop
    if ($item.PSIsContainer -or $item.Length -lt 1 -or $item.Length -gt 1048576) { throw 'Invalid legal bundle size.' }
    $bytes = [IO.File]::ReadAllBytes($item.FullName)
    if ($bytes.Length -gt 1048576 -or (Get-SkolaryLegalSha256 $bytes) -cne $ExpectedSha256) { throw 'Legal bundle integrity not confirmed.' }
    $utf8 = [Text.UTF8Encoding]::new($false,$true)
    $text = $utf8.GetString($bytes)
    $bundle = ConvertFrom-Json -InputObject $text
    if ($null -eq $bundle -or $bundle -is [array] -or
        @($bundle.PSObject.Properties.Name).Count -ne 3 -or
        @($bundle.PSObject.Properties.Name | Where-Object { $_ -cnotin @('schema','terms','privacy') }).Count -ne 0 -or
        ($bundle.schema -isnot [int] -and $bundle.schema -isnot [long]) -or $bundle.schema -ne 1) { throw 'Unknown legal bundle schema.' }
    foreach ($kind in @('terms','privacy')) {
        $doc = $bundle.$kind
        if ($null -eq $doc -or @($doc.PSObject.Properties.Name).Count -ne 4 -or
            @($doc.PSObject.Properties.Name | Where-Object { $_ -cnotin @('version','language','text','sha256') }).Count -ne 0 -or
            $doc.version -isnot [string] -or $doc.version -cnotmatch '^[A-Za-z0-9._-]{1,64}$' -or
            $doc.language -isnot [string] -or $doc.language -cnotmatch '^[a-z]{2}$' -or
            $doc.text -isnot [string] -or [string]::IsNullOrWhiteSpace($doc.text) -or
            $utf8.GetByteCount($doc.text) -gt 524288 -or $doc.sha256 -isnot [string] -or
            (Get-SkolaryLegalSha256 ($utf8.GetBytes($doc.text))) -cne $doc.sha256) { throw 'Invalid legal document.' }
    }
    return $bundle
}

# These two independent choices must both be explicit. This is not GDPR consent.
function Test-SkolaryInstallerLegalDecision {
    param([bool]$TermsAccepted, [bool]$PrivacyAcknowledged, [bool]$Confirmed)
    return ($TermsAccepted -and $PrivacyAcknowledged -and $Confirmed)
}

# Future interactive Windows packaging entry point. Returns only an in-memory
# installer-operator receipt or null; never writes files, installs anything,
# accepts on behalf of an account user, or enables the application legal gate.
function Request-SkolaryInstallerLegalAcceptance {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$ExpectedSha256)
    $bundle = Read-SkolaryInstallerLegalBundle -Path $Path -ExpectedSha256 $ExpectedSha256
    if (-not [Environment]::UserInteractive -or [Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
        throw 'Interactive STA installer session required.'
    }
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $form = [Windows.Forms.Form]::new()
    try {
        $form.Text = 'Skolary - Rechtliche Informationen'
        $form.StartPosition = 'CenterScreen'
        $form.AutoScaleMode = 'Dpi'
        $form.Size = [Drawing.Size]::new(760,660)
        $form.MinimumSize = [Drawing.Size]::new(440,440)
        $layout = [Windows.Forms.TableLayoutPanel]::new()
        $layout.Dock = 'Fill'
        $layout.Padding = [Windows.Forms.Padding]::new(12)
        $layout.ColumnCount = 1
        $layout.RowCount = 5
        $layout.RowStyles.Add([Windows.Forms.RowStyle]::new([Windows.Forms.SizeType]::AutoSize)) | Out-Null
        $layout.RowStyles.Add([Windows.Forms.RowStyle]::new([Windows.Forms.SizeType]::Percent,100)) | Out-Null
        1..3 | ForEach-Object { $layout.RowStyles.Add([Windows.Forms.RowStyle]::new([Windows.Forms.SizeType]::AutoSize)) | Out-Null }
        $heading = [Windows.Forms.Label]::new()
        $heading.AutoSize = $true
        $heading.Text = 'Bitte lies beide Dokumente vor der Installation.'
        $tabs = [Windows.Forms.TabControl]::new()
        $tabs.Dock = 'Fill'
        foreach ($kind in @('terms','privacy')) {
            $doc = $bundle.$kind
            $tab = [Windows.Forms.TabPage]::new($(if($kind -eq 'terms'){'Nutzungsbedingungen'}else{('Datenschutzerkl'+[char]0xE4+'rung')}))
            $reader = [Windows.Forms.TextBox]::new()
            $reader.Dock = 'Fill'
            $reader.Multiline = $true
            $reader.ReadOnly = $true
            $reader.ScrollBars = 'Vertical'
            $reader.WordWrap = $true
            $reader.Text = "Version: $($doc.version) | Dokumentsprache: $($doc.language)" + [Environment]::NewLine + [Environment]::NewLine + ($doc.text -replace '\r?\n',[Environment]::NewLine)
            $tab.Controls.Add($reader)
            $tabs.TabPages.Add($tab)
        }
        $terms = [Windows.Forms.CheckBox]::new()
        $terms.AutoSize = $true
        $terms.Text = 'Ich akzeptiere die Nutzungsbedingungen von Skolary (bei Minderjaehrigen mit Einwilligung der Erziehungsberechtigten).'.Replace('Minderjaehrigen',('Minderj'+[char]0xE4+'hrigen'))
        $privacy = [Windows.Forms.CheckBox]::new()
        $privacy.AutoSize = $true
        $privacy.Text = 'Ich habe die Datenschutzerklaerung zur Kenntnis genommen.'.Replace('Datenschutzerklaerung',('Datenschutzerkl'+[char]0xE4+'rung'))
        $terms.Checked = $false
        $privacy.Checked = $false
        $buttons = [Windows.Forms.FlowLayoutPanel]::new()
        $buttons.AutoSize = $true
        $buttons.Dock = 'Fill'
        $buttons.FlowDirection = 'RightToLeft'
        $accept = [Windows.Forms.Button]::new()
        $accept.AutoSize = $true
        $accept.Text = 'Akzeptieren und fortfahren'
        $accept.DialogResult = 'OK'
        $accept.Enabled = $false
        $cancel = [Windows.Forms.Button]::new()
        $cancel.AutoSize = $true
        $cancel.Text = 'Nicht akzeptieren'
        $cancel.DialogResult = 'Cancel'
        $form.CancelButton = $cancel
        $update = { $accept.Enabled = $terms.Checked -and $privacy.Checked }.GetNewClosure()
        $terms.Add_CheckedChanged($update)
        $privacy.Add_CheckedChanged($update)
        $resize = { $width = [Math]::Max(150,$layout.ClientSize.Width-38); $terms.MaximumSize=[Drawing.Size]::new($width,0); $privacy.MaximumSize=[Drawing.Size]::new($width,0) }.GetNewClosure()
        $layout.Add_Resize($resize)
        $buttons.Controls.Add($accept)
        $buttons.Controls.Add($cancel)
        $layout.Controls.Add($heading,0,0)
        $layout.Controls.Add($tabs,0,1)
        $layout.Controls.Add($terms,0,2)
        $layout.Controls.Add($privacy,0,3)
        $layout.Controls.Add($buttons,0,4)
        $form.Controls.Add($layout)
        $result = $form.ShowDialog()
        if (-not (Test-SkolaryInstallerLegalDecision -TermsAccepted $terms.Checked -PrivacyAcknowledged $privacy.Checked -Confirmed ($result -eq [Windows.Forms.DialogResult]::OK))) { return $null }
        return [pscustomobject]@{
            schema=1; purpose='installerOperatorOnly'; bundleSha256=$ExpectedSha256;
            termsVersion=$bundle.terms.version; termsSha256=$bundle.terms.sha256; termsLanguage=$bundle.terms.language;
            privacyVersion=$bundle.privacy.version; privacySha256=$bundle.privacy.sha256; privacyLanguage=$bundle.privacy.language;
            termsAccepted=$true; privacyAcknowledged=$true; uiLanguage='de'; acceptedAtUtc=[DateTime]::UtcNow.ToString('o')
        }
    } finally { $form.Dispose() }
}

Export-ModuleMember -Function Read-SkolaryInstallerLegalBundle,Test-SkolaryInstallerLegalDecision,Request-SkolaryInstallerLegalAcceptance
