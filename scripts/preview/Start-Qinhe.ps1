param([switch]$NoBrowser)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$root = $PSScriptRoot
$state = Join-Path $root '.preview'
$appPort = 18080
$dbPort = 18306
$url = "http://127.0.0.1:$appPort"

function New-LocalSecret {
    $bytes = New-Object byte[] 24
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    return ([BitConverter]::ToString($bytes)).Replace('-', '')
}

function Get-Sha256($path) {
    $stream = [IO.File]::OpenRead($path)
    $algorithm = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($algorithm.ComputeHash($stream))).Replace('-', '') }
    finally {
        $algorithm.Dispose()
        $stream.Dispose()
    }
}

function Get-OfficialRuntime($file, $uri, $checksum, $folder, $executable) {
    $runtime = Join-Path $state 'runtime'
    $marker = Join-Path $runtime ".verified-$folder"
    $entryPoint = Join-Path (Join-Path $runtime $folder) $executable
    if ((Test-Path -LiteralPath $marker) -and (Test-Path -LiteralPath $entryPoint)) {
        return $entryPoint
    }

    New-Item -Path $runtime -ItemType Directory -Force | Out-Null
    $archive = Join-Path $runtime $file
    if (!(Test-Path -LiteralPath $archive) -or
        (Get-Sha256 $archive) -ne $checksum) {
        Write-Host "Downloading $file from its official provider. First launch needs internet access."
        $partial = "$archive.part"
        $proxyArgs = @()
        if (!$env:HTTPS_PROXY -and !$env:ALL_PROXY) {
            $proxy = [Net.WebRequest]::GetSystemWebProxy().GetProxy([uri]$uri)
            if ($proxy -ne [uri]$uri) { $proxyArgs = @('--proxy', $proxy.AbsoluteUri) }
        }
        & curl.exe @proxyArgs --fail --location --retry 2 --connect-timeout 20 --speed-limit 1024 --speed-time 30 `
            --max-time 900 --silent --show-error --output $partial $uri
        if ($LASTEXITCODE -ne 0) { throw "Download failed for $file. Check your internet connection and start again." }
        if ((Get-Sha256 $partial) -ne $checksum) {
            throw "SHA-256 verification failed for $file."
        }
        Move-Item -LiteralPath $partial -Destination $archive -Force
    }

    Write-Host "Installing $folder..."
    & tar.exe -xf $archive -C $runtime
    if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $entryPoint)) {
        throw "Could not extract $file."
    }
    New-Item -Path $marker -ItemType File -Force | Out-Null
    return $entryPoint
}

function Assert-FreePort($port) {
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $port)
    try { $listener.Start() }
    catch { throw "Port $port is in use. Close the application using it and try again." }
    finally { $listener.Stop() }
}

function Wait-ForReady($process, $label, [scriptblock]$probe, $logFile) {
    $deadline = (Get-Date).AddSeconds(90)
    while ((Get-Date) -lt $deadline) {
        if ($process.HasExited) { throw "$label stopped. See $logFile." }
        if (& $probe) { return }
        Start-Sleep -Seconds 1
    }
    throw "$label did not start in time. See $logFile."
}

$lock = $null
$mysql = $null
$api = $null
$dbPassword = $null
$exitCode = 0
try {
    if (![Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITECTURE -ne 'AMD64') {
        throw 'This package requires Windows x64.'
    }
    if (!(Test-Path -LiteralPath (Join-Path $root 'supermarket-api.jar')) -or
        !(Test-Path -LiteralPath (Join-Path $root 'web/index.html'))) {
        throw 'Extract the whole ZIP to a writable folder before launching.'
    }
    New-Item -Path $state -ItemType Directory -Force | Out-Null
    $lock = [IO.File]::Open((Join-Path $state 'launch.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
    Assert-FreePort $appPort
    Assert-FreePort $dbPort

    $java = Get-OfficialRuntime 'OpenJDK17U-jre_x64_windows_hotspot_17.0.20.1_1.zip' `
        'https://github.com/adoptium/temurin17-binaries/releases/download/jdk-17.0.20.1%2B1/OpenJDK17U-jre_x64_windows_hotspot_17.0.20.1_1.zip' `
        'bc21a93923103cdaac93ee337b0ae4365e739fde36df823dd456bc67c8a9d352' 'jdk-17.0.20.1+1-jre' 'bin/java.exe'
    $mysqld = Get-OfficialRuntime 'mysql-8.0.46-winx64.zip' `
        'https://cdn.mysql.com/Downloads/MySQL-8.0/mysql-8.0.46-winx64.zip' `
        '28E9EDA019D88EFF4478D811EA2110B83F02A3966BE157FE91CC55DEF3AB0D4D' 'mysql-8.0.46-winx64' 'bin/mysqld.exe'
    $mysqlBin = Split-Path -Parent $mysqld
    $mysqlAdmin = Join-Path $mysqlBin 'mysqladmin.exe'
    $mysqlBase = Split-Path -Parent $mysqlBin
    $data = Join-Path $state 'mysql-data'
    $secretFile = Join-Path $state 'db-password.txt'
    if (!(Test-Path -LiteralPath $secretFile)) {
        [IO.File]::WriteAllText($secretFile, (New-LocalSecret))
    }
    $dbPassword = [IO.File]::ReadAllText($secretFile)
    $dbLog = Join-Path $state 'mysql-error.log'
    $initSql = Join-Path $state 'mysql-init.sql'
    $mysqlArguments = @('--no-defaults', ('--basedir="{0}"' -f $mysqlBase),
        ('--datadir="{0}"' -f $data), ('--log-error="{0}"' -f $dbLog))
    if (!(Test-Path -LiteralPath (Join-Path $data 'mysql'))) {
        Write-Host 'Initializing a local MySQL database...'
        $sql = "CREATE DATABASE IF NOT EXISTS qinhe_preview CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;`n" +
            "ALTER USER 'root'@'localhost' IDENTIFIED BY '$dbPassword';"
        [IO.File]::WriteAllText($initSql, $sql)
        $init = Start-Process -FilePath $mysqld -ArgumentList ($mysqlArguments + '--initialize-insecure') `
            -WindowStyle Hidden -Wait -PassThru
        if ($init.ExitCode -ne 0) { throw "MySQL initialization failed. See $dbLog and check the Visual C++ x64 runtime." }
    }
    $mysqlArguments += @('--bind-address=127.0.0.1', "--port=$dbPort", '--mysqlx=OFF', '--local-infile=OFF')
    if (Test-Path -LiteralPath $initSql) { $mysqlArguments += ('--init-file="{0}"' -f $initSql) }
    $mysql = Start-Process -FilePath $mysqld -ArgumentList $mysqlArguments -WindowStyle Hidden -PassThru
    Write-Host 'Starting MySQL...'
    $env:MYSQL_PWD = $dbPassword
    $mysqlConnection = @('--no-defaults', '--protocol=TCP', '--host=127.0.0.1', "--port=$dbPort", '--user=root')
    Wait-ForReady $mysql 'MySQL' {
        $ErrorActionPreference = 'Continue'
        $client = Join-Path $mysqlBin 'mysql.exe'
        $result = & $client @mysqlConnection --batch --skip-column-names '--execute=SELECT 1' 2>$null
        $LASTEXITCODE -eq 0 -and $result -eq '1'
    } $dbLog
    if (Test-Path -LiteralPath $initSql) { Remove-Item -LiteralPath $initSql }
    Remove-Item Env:MYSQL_PWD -ErrorAction SilentlyContinue

    $env:SPRING_PROFILES_ACTIVE = 'dev,preview'
    $env:SERVER_ADDRESS = '127.0.0.1'
    $env:SERVER_PORT = "$appPort"
    $env:DB_URL = "jdbc:mysql://127.0.0.1:$dbPort/qinhe_preview?characterEncoding=utf8&serverTimezone=Asia/Shanghai&allowPublicKeyRetrieval=true&useSSL=false"
    $env:DB_USERNAME = 'root'
    $env:DB_PASSWORD = $dbPassword
    $env:JWT_SECRET = New-LocalSecret
    $env:UPLOAD_DIR = '.preview/uploads'
    $appLog = Join-Path $state 'app.log'
    $api = Start-Process -FilePath $java -ArgumentList '-jar supermarket-api.jar' -WorkingDirectory $root `
        -WindowStyle Hidden -PassThru -RedirectStandardOutput $appLog `
        -RedirectStandardError (Join-Path $state 'app-error.log')
    Write-Host 'Starting Qinghe Supermarket...'
    Wait-ForReady $api 'Application' {
        try { (Invoke-RestMethod -Uri "$url/actuator/health" -TimeoutSec 3).status -eq 'UP' }
        catch { $false }
    } $appLog

    Write-Host "Ready: $url/login"
    Write-Host 'Demo login: admin / Passw0rd!'
    if (!$NoBrowser) { Start-Process "$url/login" }
    Write-Host 'Press Enter here to stop. Local demo data is saved.'
    [void][Console]::ReadLine()
} catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    $exitCode = 1
} finally {
    if ($api -and !$api.HasExited) { Stop-Process -InputObject $api }
    if ($mysql -and !$mysql.HasExited) {
        $env:MYSQL_PWD = $dbPassword
        & $mysqlAdmin @mysqlConnection shutdown
        if (!$mysql.WaitForExit(10000)) { Stop-Process -InputObject $mysql }
    }
    Remove-Item Env:MYSQL_PWD -ErrorAction SilentlyContinue
    if ($lock) { $lock.Dispose() }
}
exit $exitCode
