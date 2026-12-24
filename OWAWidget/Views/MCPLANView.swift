import AppKit
import SwiftUI

struct MCPLANView: View {
    @ObservedObject private var lan = MCPLAN.shared
    @EnvironmentObject private var locale: LocalizationService
    @State private var hosts = ""
    @State private var automatic = true
    @State private var local = [String]()
    @State private var peer = ""
    @State private var mail = false
    @State private var copied = false
    @State private var selected = ""

    private var enabled: Bool { !lan.config.hosts.isEmpty }
    private var valid: Bool {
        guard let addresses = LANConfig.addresses(hosts), LANConfig.addresses(peer) == [peer] else { return false }
        return !addresses.contains(peer)
    }

    var body: some View {
        Section(locale.tr("lan.title")) {
            Text(locale.tr("lan.warning")).foregroundStyle(.orange).font(.app(.footnote))
            LabeledContent(locale.tr("lan.hosts")) {
                TextField(locale.tr("lan.hosts"), text: Binding(get: { hosts }, set: {
                    automatic = false
                    hosts = $0
                })).labelsHidden().help(locale.tr("lan.hostsHelp"))
                if !local.isEmpty {
                    Menu {
                        Button(locale.tr("lan.auto")) {
                            automatic = true
                            hosts = LANConfig.suggestedHost(for: peer, local: local)
                        }
                        ForEach(local, id: \.self) { ip in
                            Button(ip) { automatic = false; hosts = ip }
                        }
                    } label: { Image(systemName: "network") }
                    .fixedSize()
                    .accessibilityLabel(locale.tr("lan.hosts"))
                }
            }.disabled(enabled)
            TextField(locale.tr("lan.peer"), text: $peer).disabled(enabled)
            Toggle(locale.tr("lan.enable"), isOn: Binding(get: { enabled }, set: { on in
                if on, valid, let addresses = LANConfig.addresses(hosts) {
                    lan.configure(LANConfig(hosts: addresses, peer: peer))
                } else if !on { lan.configure(LANConfig()) }
            })).disabled(!enabled && !valid)
            if lan.saveFailed { Text(locale.tr("lan.failed")).foregroundStyle(.red) }
            if enabled {
                LabeledContent(locale.tr("lan.active"), value: lan.available.joined(separator: ", ").isEmpty ? "—" : lan.available.joined(separator: ", "))
                if lan.config.digest != nil {
                    Text(locale.tr("lan.expires") + " " + lan.config.expires.formatted())
                    if lan.config.mail { Text(locale.tr("lan.mail")) }
                    Button(locale.tr("lan.revoke")) {
                        lan.configure(LANConfig(hosts: lan.config.hosts, peer: peer))
                    }
                }
                pairing
            }
        }
        .onAppear {
            local = LANConfig.localAddresses()
            if enabled {
                automatic = false
                hosts = lan.config.hosts.joined(separator: ", ")
                peer = lan.config.peer
            } else if automatic {
                hosts = LANConfig.suggestedHost(for: peer, local: local)
            }
        }
        .onChange(of: peer) { value in
            guard automatic, !enabled else { return }
            local = LANConfig.localAddresses()
            hosts = LANConfig.suggestedHost(for: value, local: local)
        }
    }

    @ViewBuilder private var pairing: some View {
        if let deadline = lan.deadline {
            Text(deadline, style: .timer)
            if let item = lan.pending {
                Text(locale.tr("lan.compare"))
                Text(verbatim: "\(peer) · \(item.code)").font(.title.monospacedDigit())
                Toggle(locale.tr("lan.mail"), isOn: $mail)
                Button(locale.tr("lan.allow")) { _ = lan.approve(item.id, mail: mail) }
            } else if let first = lan.available.first {
                let host = lan.available.contains(selected) ? selected : first
                Picker(locale.tr("lan.address"), selection: Binding(get: { host }, set: { selected = $0; copied = false })) {
                    ForEach(lan.available, id: \.self) { Text(verbatim: $0).tag($0) }
                }
                Button(locale.tr(copied ? "lan.copied" : "lan.copy")) {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(locale.tr("lan.task") + "\n" + Self.command(host), forType: .string)
                }
            }
            Button(locale.tr("lan.deny")) { lan.cancel() }
        } else {
            Button(locale.tr("lan.add")) {
                copied = false
                mail = false
                lan.open()
            }.disabled(lan.available.isEmpty)
        }
    }

    static func command(_ host: String) -> String {
        """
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
        """
    }
}
