# Run in the extracted Windows bundle. No developer tools required.
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
$failed = 0
& .\run-windows.exe --exe build/windows
if ($LASTEXITCODE -ne 0) { $failed++ }
foreach ($name in 'packed','selection','views','packed_matrix') {
    & ".\portable\$name.exe"
    if ($LASTEXITCODE -ne 0) { $failed++ }
}
$lines = & .\portable\packed_cross.exe
if ($LASTEXITCODE -ne 0) { $failed++ }
$lines | Set-Content -Encoding ASCII measurements.csv
$expected = @{}
foreach ($row in Import-Csv reference.csv) {
    $expected["$($row.kernel)/$($row.round)"] = $row.checksum
}
if ($expected.Count -ne 205) { throw 'Incomplete reference' }
foreach ($row in Import-Csv measurements.csv) {
    $key = "$($row.kernel)/$($row.round)"
    if (!$expected.ContainsKey($key) -or $row.checksum -cne $expected[$key] -or [long]$row.ns -lt 0) {
        Write-Warning "Invalid result for $key"
        $failed++
    }
    $expected.Remove($key)
}
if ($expected.Count -ne 0) { $failed++ }
if ($failed) { throw "$failed failing suites or measurements" }
Write-Output 'Windows tests and all 205 measurements passed'
