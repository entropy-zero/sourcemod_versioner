Write-Output "==========================="
Write-Output "BUILDING CUBEMAPS STARTED"
Write-Output "==========================="

Write-Output "Building cubemaps in entropyzero2 sourcemod"

Remove-Item -Path "..\..\common\EntropyZero2\bin\sourcevr.dll" -Force
Start-Process -FilePath "..\..\common\EntropyZero2\hl2.exe" -ArgumentList "-game `"${pwd}`" -autocubemap `"${pwd}/tools/autocubemap_ez2.txt`" -novid -exit" -Wait -ErrorAction 'silentlycontinue'

Write-Output "==========================="
Write-Output "BUILDING CUBEMAPS COMPLETED"
Write-Output "==========================="