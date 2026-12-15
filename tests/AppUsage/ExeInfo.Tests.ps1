BeforeAll { . "$PSScriptRoot\_Import.ps1" }

Describe 'ConvertFrom-AUExeInfo' {
    Context 'Win32 fingerprint' {
        BeforeAll {
            $r = ConvertFrom-AUExeInfo '!!schtasks.exe!2094/07/13:03:16:52!4a9a3!'
        }

        It 'is Kind Win32' {
            $r.Kind | Should -Be 'Win32'
        }

        It 'returns the exe name' {
            $r.ExeName | Should -Be 'schtasks.exe'
        }

        It 'returns the PE link time as a Utc date' {
            $r.LinkTimeUtc | Should -Be ([datetime]::new(2094, 7, 13, 3, 16, 52, [DateTimeKind]::Utc))
            # Should -Be on datetimes compares ticks only, so assert Kind separately (F61).
            $r.LinkTimeUtc.Kind | Should -Be 'Utc'
        }

        It 'returns the PE CheckSum as a uint32' {
            $r.CheckSum | Should -Be 0x4a9a3
            $r.CheckSum | Should -BeOfType [uint32]
        }
    }

    It 'lowercases the exe name' {
        (ConvertFrom-AUExeInfo '!!ProbeOnE.exe!2026/11/20:01:08:02!0!').ExeName | Should -Be 'probeone.exe'
    }

    It 'keeps a zero CheckSum as 0, not null' {
        $r = ConvertFrom-AUExeInfo '!!ProbeOnE.exe!2026/11/20:01:08:02!0!'
        $r.CheckSum | Should -Be 0
        $r.CheckSum | Should -BeOfType [uint32]
        $r.LinkTimeUtc | Should -Be ([datetime]::new(2026, 11, 20, 1, 8, 2, [DateTimeKind]::Utc))
        $r.LinkTimeUtc.Kind | Should -Be 'Utc'
    }

    It 'reads the largest CheckSum without overflow' {
        (ConvertFrom-AUExeInfo '!!a.exe!2026/11/20:01:08:02!FFFFFFFF!').CheckSum | Should -Be ([uint32]::MaxValue)
    }

    It 'returns null link time and CheckSum when those fields do not parse' {
        $r = ConvertFrom-AUExeInfo '!!a.exe!2026/13/40:99:00:00!xyz!'
        $r.Kind | Should -Be 'Win32'
        $r.ExeName | Should -Be 'a.exe'
        $r.LinkTimeUtc | Should -BeNullOrEmpty
        $r.CheckSum | Should -BeNullOrEmpty
    }

    It 'classifies a package full name as Package' {
        (ConvertFrom-AUExeInfo 'Microsoft.WindowsCalculator_11.2405.2.0_x64__8wekyb3d8bbwe').Kind | Should -Be 'Package'
    }

    It 'classifies a package family name with an app ID as Package' {
        (ConvertFrom-AUExeInfo 'Microsoft.WindowsCalculator_8wekyb3d8bbwe!App').Kind | Should -Be 'Package'
    }

    It 'gives a Package no exe name, link time, or CheckSum' {
        $r = ConvertFrom-AUExeInfo 'Microsoft.WindowsCalculator_11.2405.2.0_x64__8wekyb3d8bbwe'
        $r.ExeName | Should -BeNullOrEmpty
        $r.LinkTimeUtc | Should -BeNullOrEmpty
        $r.CheckSum | Should -BeNullOrEmpty
    }

    It 'classifies an empty value as Other with no exe name' {
        $r = ConvertFrom-AUExeInfo ''
        $r.Kind | Should -Be 'Other'
        $r.ExeName | Should -BeNullOrEmpty
    }

    It 'classifies a null value as Other' {
        (ConvertFrom-AUExeInfo $null).Kind | Should -Be 'Other'
    }

    It 'classifies a kernel path as Other and takes the lowercase file name' {
        $r = ConvertFrom-AUExeInfo '\Device\HarddiskVolume3\Windows\System32\SvcHost.exe'
        $r.Kind | Should -Be 'Other'
        $r.ExeName | Should -Be 'svchost.exe'
        $r.LinkTimeUtc | Should -BeNullOrEmpty
        $r.CheckSum | Should -BeNullOrEmpty
    }

    It 'classifies a plain name as Other and lowercases it' {
        (ConvertFrom-AUExeInfo 'System').ExeName | Should -Be 'system'
    }
}

Describe 'ConvertFrom-AUExeInfo packaged IDs (D53 a)' {
    BeforeAll {
        $script:Teams = 'MSTeams_26304.1207.5384.858_x64__8wekyb3d8bbwe!MSTeams!msedgewebview2.exe!2026/11/13:11:35:07!45a984!'
        $script:Evidence = @(
            $script:Teams
            'Microsoft.Windows.StartMenuExperienceHost_10.0.26100.4768_neutral_neutral_cw5n1h2txyewy!FullTrustApp!StartMenuExperienceHost.exe!2078/03/20:12:52:31!43c04!'
            'Claude_6.6395.0.0_x64__pzs8sxrjxfjjc!Claude!cowork-svc.exe!1970/01/01:00:00:00!d215c5!'
            'Microsoft.WindowsCalculator_11.2607.0.0_x64__8wekyb3d8bbwe!App!CalculatorApp.exe!2026/08/05:17:11:30!0!'
            'AdobeNotificationClient_7.0.7.25_x64__enpm4xejd91yc!runtimebroker07f4358a809ac99a64a67c1!RuntimeBroker.exe!2059/09/25:22:12:04!25e3e!'
            'AppUp.IntelArcSoftware_26.36.2702.0_x64__8j3eq9eme6ctt!INTELGRAPHICSSOFTWARE!IntelGraphicsSoftware.Service.Graphics.exe!2026/04/29:12:56:32!58e44!'
        )
    }

    It 'parses a packaged ID by its ! segments: Kind Package, the exe name, link time, and CheckSum' {
        $r = ConvertFrom-AUExeInfo $script:Teams
        $r.Kind | Should -Be 'Package'
        $r.ExeName | Should -Be 'msedgewebview2.exe'
        $r.LinkTimeUtc | Should -Be ([datetime]::new(2026, 11, 13, 11, 35, 7, [DateTimeKind]::Utc))
        # Should -Be on datetimes compares ticks only, so assert Kind separately (F61).
        $r.LinkTimeUtc.Kind | Should -Be 'Utc'
        $r.CheckSum | Should -Be 0x45a984
        $r.CheckSum | Should -BeOfType [uint32]
    }

    It 'takes the lowercase third segment as the exe name' {
        (ConvertFrom-AUExeInfo $script:Evidence[1]).ExeName | Should -Be 'startmenuexperiencehost.exe'
        (ConvertFrom-AUExeInfo $script:Evidence[2]).ExeName | Should -Be 'cowork-svc.exe'
        (ConvertFrom-AUExeInfo $script:Evidence[4]).ExeName | Should -Be 'runtimebroker.exe'
    }

    It 'keeps a zero CheckSum as 0, not null' {
        $r = ConvertFrom-AUExeInfo $script:Evidence[3]
        $r.CheckSum | Should -Be 0
        $r.CheckSum | Should -BeOfType [uint32]
    }

    It 'never splits a packaged ID as a path' {
        foreach ($Id in $script:Evidence)
        {
            $r = ConvertFrom-AUExeInfo $Id
            $r.Kind | Should -Be 'Package' -Because $Id
            $r.ExeName | Should -Not -BeNullOrEmpty -Because $Id
            $r.ExeName | Should -Not -Match '[/!\\]' -Because $Id
            $r.ExeName | Should -BeLike '*.exe' -Because $Id
        }
    }

    It 'keeps the two-segment form: Kind Package and no exe name' {
        $p = ConvertFrom-AUExeInfo 'Microsoft.WindowsCalculator_8wekyb3d8bbwe!App'
        $p.Kind | Should -Be 'Package'
        $p.ExeName | Should -BeNullOrEmpty
    }

    It 'parses a packaged-form ID whose first segment is not a package name by its segments, as Kind Other (Ruling 2)' {
        $o = ConvertFrom-AUExeInfo 'not a package!App!tool.exe!2026/01/01:00:00:00!1a!'
        $o.Kind | Should -Be 'Other'
        $o.ExeName | Should -Be 'tool.exe'
        $o.LinkTimeUtc | Should -Be ([datetime]::new(2026, 1, 1, 0, 0, 0, [DateTimeKind]::Utc))
        $o.CheckSum | Should -Be 0x1a
    }
}
