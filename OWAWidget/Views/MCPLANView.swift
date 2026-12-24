import AppKit
import SwiftUI

struct MCPLANView: View {
    @ObservedObject private var lan = MCPLAN.shared
    @EnvironmentObject private var locale: LocalizationService
    @State private var hosts = ""
    @State private var automatic = true
    @State private var local = [String]()
    @State private var mail = false
    @State private var copied = false
    @State private var selected = ""
    @State private var adding = false
    @State private var extra = ""
    @State private var transportCopied = false

    private var enabled: Bool { !lan.config.hosts.isEmpty }
    private var valid: Bool { LANConfig.addresses(hosts) != nil }

    private func copyCommand(_ host: String) {
        NSPasteboard.general.clearContents()
        copied = NSPasteboard.general.setString(locale.tr("lan.task") + "\n" + Self.command(host), forType: .string)
        if copied {
            mail = false
            lan.open()
        }
    }

    var body: some View {
        Section(locale.tr("lan.title")) {
            Text(locale.tr("lan.warning")).foregroundStyle(.orange).font(.app(.footnote))
            if enabled {
                serverAddresses
            } else {
                LabeledContent(locale.tr("lan.hosts")) {
                    TextField(locale.tr("lan.hosts"), text: Binding(get: { hosts }, set: {
                        automatic = false
                        hosts = $0
                    })).labelsHidden().help(locale.tr("lan.hostsHelp"))
                    if !local.isEmpty {
                        Menu {
                            Button(locale.tr("lan.auto")) {
                                automatic = true
                                hosts = LANConfig.suggestedHost(for: lan.config.peer, local: local)
                            }
                            ForEach(local, id: \.self) { ip in
                                Button(ip) { automatic = false; hosts = ip }
                            }
                        } label: { Image(systemName: "network") }
                        .fixedSize()
                        .accessibilityLabel(locale.tr("lan.hosts"))
                    }
                }
            }
            Toggle(locale.tr("lan.enable"), isOn: Binding(get: { enabled }, set: { on in
                if on, valid, let addresses = LANConfig.addresses(hosts) {
                    lan.configure(LANConfig(hosts: addresses))
                } else if !on {
                    hosts = lan.config.hosts.joined(separator: ", ")
                    adding = false
                    lan.configure(LANConfig())
                }
            })).disabled(!enabled && !valid)
            if lan.saveFailed { Text(locale.tr("lan.failed")).foregroundStyle(.red) }
            if enabled {
                LabeledContent(locale.tr("lan.active"), value: lan.available.joined(separator: ", ").isEmpty ? "—" : lan.available.joined(separator: ", "))
                if lan.config.digest != nil {
                    LabeledContent(locale.tr("lan.peer"), value: lan.config.peer)
                    Text(locale.tr("lan.expires") + " " + lan.config.expires.formatted())
                    Text(locale.tr(lan.config.mail ? "lan.mailOn" : "lan.mailOff"))
                    if lan.config.hosts.count > 1 {
                        Text(locale.tr("lan.switchHelp")).font(.app(.footnote))
                        Button(locale.tr(transportCopied ? "lan.switchCopied" : "lan.switchCopy")) {
                            guard let url = Bundle.main.url(forResource: "owa_lan", withExtension: "txt"),
                                  let source = try? String(contentsOf: url, encoding: .utf8) else { return }
                            let args = lan.config.hosts.joined(separator: " ")
                            let task = locale.tr("lan.switchTask") + "\npython3 -I owa_lan.py --install " + args
                            NSPasteboard.general.clearContents()
                            transportCopied = NSPasteboard.general.setString(
                                task + "\n```python\n" + source + "\n```", forType: .string)
                        }
                    }
                    Button(locale.tr("lan.revoke")) {
                        lan.configure(LANConfig(hosts: lan.config.hosts))
                    }
                }
                pairing
            }
        }
        .onChange(of: lan.config.hosts) { _ in transportCopied = false }
        .onAppear {
            local = LANConfig.localAddresses()
            if enabled {
                automatic = false
                hosts = lan.config.hosts.joined(separator: ", ")
            } else if automatic {
                hosts = LANConfig.suggestedHost(for: lan.config.peer, local: local)
            }
        }
    }

    @ViewBuilder private var serverAddresses: some View {
        ForEach(lan.config.hosts, id: \.self) { ip in
            LabeledContent(locale.tr("lan.hosts")) {
                Text(verbatim: ip).monospacedDigit()
                if !lan.available.contains(ip) { Text(locale.tr("lan.offline")).foregroundStyle(.secondary) }
                if lan.config.hosts.count > 1 {
                    Button {
                        lan.updateHosts(lan.config.hosts.filter { $0 != ip })
                    } label: { Image(systemName: "minus.circle") }
                    .accessibilityLabel(locale.tr("lan.removeHost"))
                    .disabled(lan.deadline != nil)
                }
            }
        }
        if adding {
            TextField(locale.tr("lan.newHost"), text: $extra)
            ForEach(local.filter { !lan.config.hosts.contains($0) && $0 != lan.config.peer }, id: \.self) { ip in
                Button(ip) { extra = ip }
            }
            HStack {
                Button(locale.tr("lan.saveHost")) {
                    let ip = extra.trimmingCharacters(in: .whitespaces)
                    lan.updateHosts(lan.config.hosts + [ip])
                    if lan.config.hosts.contains(ip) { adding = false }
                }.disabled(!canAdd || lan.deadline != nil)
                Button(locale.tr("lan.cancelHost")) { adding = false }
            }
        } else if lan.config.hosts.count < 8 {
            Button(locale.tr("lan.addHost")) {
                local = LANConfig.localAddresses()
                extra = ""
                adding = true
            }.disabled(lan.deadline != nil)
        }
    }

    private var canAdd: Bool {
        let ip = extra.trimmingCharacters(in: .whitespaces)
        return LANConfig.addresses(ip) == [ip] && ip != lan.config.peer && !lan.config.hosts.contains(ip)
    }

    @ViewBuilder private var pairing: some View {
        if let item = lan.pending {
            LabeledContent(locale.tr("lan.request"), value: item.peer)
            LabeledContent(locale.tr("lan.code")) {
                Text(verbatim: item.code).font(.title.monospacedDigit())
            }
            Text(locale.tr("lan.compare"))
            Toggle(locale.tr("lan.mail"), isOn: $mail)
            Button(locale.tr("lan.allow")) { _ = lan.approve(item.id, mail: mail) }
        } else if let first = lan.available.first {
            let host = lan.available.contains(selected) ? selected : first
            if lan.available.count > 1 {
                Picker(locale.tr("lan.address"), selection: Binding(get: { host }, set: { selected = $0; copied = false })) {
                    ForEach(lan.available, id: \.self) { Text(verbatim: $0).tag($0) }
                }
            }
            Button(locale.tr(copied && lan.deadline != nil ? "lan.copied" : "lan.copy")) {
                copyCommand(host)
            }
        }
        if let deadline = lan.deadline {
            LabeledContent(locale.tr(lan.pending == nil ? "lan.wait" : "lan.remaining")) {
                Text(deadline, style: .timer)
            }
            Button(locale.tr("lan.deny")) { lan.cancel() }
        }
    }

    static func command(_ host: String) -> String {
        """
        Windows · PowerShell
        ```powershell
        & {
          $ErrorActionPreference = 'Stop'
          Get-Command codex -ErrorAction Stop | Out-Null
          Add-Type -AssemblyName System.Net.Http
          $handler = New-Object System.Net.Http.HttpClientHandler
          $handler.UseProxy = $false
          $handler.AllowAutoRedirect = $false
          $http = New-Object System.Net.Http.HttpClient($handler)
          $http.Timeout = [TimeSpan]::FromSeconds(10)
          try {
            $b = New-Object byte[] 32
            [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b)
            $token = [BitConverter]::ToString($b).Replace('-','').ToLowerInvariant()
            $hash = [Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::ASCII.GetBytes($token))
            $body = @{digest=[BitConverter]::ToString($hash).Replace('-','').ToLowerInvariant()} | ConvertTo-Json -Compress
            function Request-OWAPair($path) {
              $data = New-Object System.Net.Http.StringContent($body,[Text.Encoding]::UTF8,'application/json')
              $r = $http.PostAsync('http://\(host):8805'+$path,$data).GetAwaiter().GetResult()
              if ([int]$r.StatusCode -ne 200) { throw ('Pairing HTTP '+[int]$r.StatusCode) }
              $r.Content.ReadAsStringAsync().GetAwaiter().GetResult() | ConvertFrom-Json
            }
            $code = (Request-OWAPair '/pair').code
            if ($code -notmatch '^[0-9]{6}$') { throw 'Invalid pairing code' }
            Write-Host "OWA MCP code $code"
            for ($i=0; $i -lt 61; $i++) {
              Start-Sleep -Seconds 2
              $state = (Request-OWAPair '/pair/status').state
              if ($state -eq 'approved') {
                [Environment]::SetEnvironmentVariable('OWA_LAN_TOKEN',$token,'User')
                $env:OWA_LAN_TOKEN = $token
                codex mcp add owa-lan --url http://\(host):8805/mcp --bearer-token-env-var OWA_LAN_TOKEN
                if ($LASTEXITCODE -ne 0) { throw 'Codex registration failed' }
                Write-Host 'Approved'
                return
              }
              if ($state -ne 'pending') { throw 'Pairing denied' }
            }
            throw 'Pairing expired'
          } finally { $http.Dispose() }
        }
        ```

        macOS / Linux · Python 3
        ```sh
        python3 - <<'OWA_PAIR'
        import hashlib, http.client, json, os, pathlib, re, secrets, shutil, subprocess, tempfile, time
        host = "\(host)"
        if not shutil.which("codex"):
            raise SystemExit("Codex CLI required")
        home = pathlib.Path(os.environ.get("CODEX_HOME") or "~/.codex").expanduser()
        home.mkdir(mode=0o700, parents=True, exist_ok=True)
        env = home / ".env"
        key = "OWA_LAN_TOKEN"
        if env.is_symlink() or (env.exists() and not env.is_file()):
            raise SystemExit("Check CODEX_HOME/.env")
        token = secrets.token_hex(32)
        body = json.dumps({"digest": hashlib.sha256(token.encode()).hexdigest()})
        def request(path):
            conn = http.client.HTTPConnection(host, 8805, timeout=10)
            try:
                conn.request("POST", path, body, {"Content-Type": "application/json"})
                result = conn.getresponse()
                if result.status != 200:
                    raise SystemExit("Pairing HTTP %d" % result.status)
                return json.loads(result.read(4096))
            finally:
                conn.close()
        code = request("/pair").get("code", "")
        if not re.fullmatch("[0-9]{6}", code):
            raise SystemExit("Invalid pairing code")
        print("OWA MCP code", code, flush=True)
        for _ in range(61):
            time.sleep(2)
            state = request("/pair/status").get("state")
            if state == "approved":
                break
            if state != "pending":
                raise SystemExit("Pairing denied")
        else:
            raise SystemExit("Pairing expired")
        old = env.read_bytes() if env.exists() else b""
        lines = [line for line in old.splitlines(keepends=True)
                 if not re.match(rb"^\\s*(?:export\\s+)?OWA_LAN_TOKEN\\s*=", line)]
        with tempfile.NamedTemporaryFile(dir=home, delete=False) as out:
            try:
                out.writelines(lines)
                if lines and not lines[-1].endswith(b"\\n"):
                    out.write(b"\\n")
                out.write((key + "=" + token + "\\n").encode())
                out.close()
                os.replace(out.name, env)
            finally:
                if os.path.exists(out.name):
                    os.unlink(out.name)
        os.environ[key] = token
        subprocess.run(["codex", "mcp", "add", "owa-lan", "--url", "http://" + host + ":8805/mcp",
                        "--bearer-token-env-var", key], check=True)
        print("Approved")
        OWA_PAIR
        ```
        """
    }
}
