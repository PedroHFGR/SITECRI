$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$port = 4173
$logPath = Join-Path $root "server.runtime.log"
function Write-Log {
    param([string]$Message)
    Add-Content -LiteralPath $logPath -Value ("[{0}] {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Message)
}

Write-Log "Starting server"
$listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $port)
$listener.Start()

Write-Host "Serving $root at http://127.0.0.1:$port/"

function Send-Response {
    param(
        [System.Net.Sockets.TcpClient]$Client,
        [int]$Status,
        [string]$ContentType,
        [byte[]]$Body
    )

    $reason = if ($Status -eq 200) { "OK" } elseif ($Status -eq 404) { "Not Found" } else { "Server Error" }
    $header = "HTTP/1.1 $Status $reason`r`nContent-Type: $ContentType`r`nContent-Length: $($Body.Length)`r`nCache-Control: no-store`r`nConnection: close`r`n`r`n"
    $headerBytes = [System.Text.Encoding]::ASCII.GetBytes($header)
    $stream = $Client.GetStream()
    $stream.Write($headerBytes, 0, $headerBytes.Length)
    $stream.Write($Body, 0, $Body.Length)
    $stream.Flush()
    $Client.Close()
}

while ($true) {
    try {
    $client = $listener.AcceptTcpClient()
    try {
        $stream = $client.GetStream()
        $buffer = New-Object byte[] 4096
        $read = $stream.Read($buffer, 0, $buffer.Length)
        $request = [System.Text.Encoding]::ASCII.GetString($buffer, 0, $read)
        $firstLine = ($request -split "`r?`n")[0]
        $parts = $firstLine -split " "
        $requestPath = if ($parts.Length -ge 2) { $parts[1] } else { "/" }
        $requestPath = ($requestPath -split "\?")[0]
        $requestPath = [Uri]::UnescapeDataString($requestPath.TrimStart("/"))
        if ([string]::IsNullOrWhiteSpace($requestPath)) {
            $requestPath = "index.html"
        }

        $fullPath = Join-Path $root $requestPath
        $resolvedRoot = [System.IO.Path]::GetFullPath($root)
        $resolvedPath = [System.IO.Path]::GetFullPath($fullPath)

        if (-not $resolvedPath.StartsWith($resolvedRoot, [System.StringComparison]::OrdinalIgnoreCase) -or -not (Test-Path -LiteralPath $resolvedPath -PathType Leaf)) {
            Send-Response -Client $client -Status 404 -ContentType "text/plain; charset=utf-8" -Body ([System.Text.Encoding]::UTF8.GetBytes("Not found"))
            continue
        }

        $extension = [System.IO.Path]::GetExtension($resolvedPath).ToLowerInvariant()
        $contentType = switch ($extension) {
            ".html" { "text/html; charset=utf-8" }
            ".css" { "text/css; charset=utf-8" }
            ".js" { "application/javascript; charset=utf-8" }
            ".svg" { "image/svg+xml" }
            ".png" { "image/png" }
            ".jpg" { "image/jpeg" }
            ".jpeg" { "image/jpeg" }
            default { "application/octet-stream" }
        }

        Send-Response -Client $client -Status 200 -ContentType $contentType -Body ([System.IO.File]::ReadAllBytes($resolvedPath))
    }
    catch {
        Write-Log ("Request error: " + $_.Exception.Message)
        if ($client.Connected) {
            try {
                Send-Response -Client $client -Status 500 -ContentType "text/plain; charset=utf-8" -Body ([System.Text.Encoding]::UTF8.GetBytes("Server error"))
            }
            catch {
                Write-Log ("Failed sending 500: " + $_.Exception.Message)
            }
        }
    }
    }
    catch {
        Write-Log ("Loop error: " + $_.Exception.Message)
        Start-Sleep -Milliseconds 250
    }
}
