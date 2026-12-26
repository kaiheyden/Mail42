#!/usr/bin/env bash
# Prüft den C#-Code der Windows-App vorab auf einem Rechner ohne Windows (z. B. Linux): Typen, Namen, Aufrufe.
# Die Oberfläche selbst (XAML) baut nur unter Windows; hier stehen für alle x:Name-Felder Platzhalter.
# Am Ende meldet der Build einen Fehler zu MakePri.exe: Das Werkzeug gibt es nur unter Windows, der C#-Code
# ist dann bereits fehlerfrei übersetzt. Aufruf: apps/windows/tests/typecheck.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
work="${TMPDIR:-/tmp}/mail42-typecheck"
mkdir -p "$work"
version="$(grep -o 'Microsoft.WindowsAppSDK" Version="[^"]*' "$here/Mail42.App/Mail42.App.csproj" | sed 's/.*="//')"
cat > "$work/chk.csproj" <<XML
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <OutputType>Library</OutputType>
    <TargetFramework>net8.0-windows10.0.19041.0</TargetFramework>
    <TargetPlatformMinVersion>10.0.17763.0</TargetPlatformMinVersion>
    <EnableWindowsTargeting>true</EnableWindowsTargeting>
    <RootNamespace>Mail42</RootNamespace>
    <Nullable>enable</Nullable>
    <ImplicitUsings>enable</ImplicitUsings>
    <EnableDefaultCompileItems>false</EnableDefaultCompileItems>
    <WindowsPackageType>None</WindowsPackageType>
    <AllowUnsafeBlocks>true</AllowUnsafeBlocks>
  </PropertyGroup>
  <ItemGroup>
    <PackageReference Include="Microsoft.WindowsAppSDK" Version="$version" />
    <Compile Include="$here/Mail42.App/**/*.cs" Exclude="$here/Mail42.App/obj/**;$here/Mail42.App/bin/**" />
    <Compile Include="$here/Mail42.Bindings/**/*.cs" Exclude="$here/Mail42.Bindings/obj/**;$here/Mail42.Bindings/bin/**" />
    <Compile Include="Stubs.g.cs" />
  </ItemGroup>
</Project>
XML
python3 - "$here/Mail42.App" "$work/Stubs.g.cs" <<'PY'
import glob, re, sys, xml.dom.minidom
app, target = sys.argv[1], sys.argv[2]
places = {
    'Shapes': {'Rectangle', 'Ellipse', 'Path', 'Line', 'Polygon', 'Polyline'},
    'Media': {'ScaleTransform', 'TranslateTransform', 'RotateTransform', 'RectangleGeometry', 'CompositeTransform',
              'SolidColorBrush', 'LinearGradientBrush', 'GradientStop', 'TransformGroup', 'SkewTransform', 'ImageBrush',
              'RadialGradientBrush'},
    'Media.Animation': {'Storyboard', 'DoubleAnimation', 'DoubleAnimationUsingKeyFrames', 'ColorAnimation'},
    'Documents': {'Run', 'Hyperlink', 'Span', 'Bold'},
    'Controls.Primitives': {'Popup', 'ToggleButton', 'RepeatButton', 'Thumb'},
}
out, bad = [], 0
for f in sorted(glob.glob(app + '/**/*.xaml', recursive=True)):
    if '/obj/' in f or '/bin/' in f:
        continue
    s = open(f, encoding='utf-8').read()
    try:
        xml.dom.minidom.parseString(s.encode('utf-8'))
    except Exception as e:
        print(f'XAML nicht wohlgeformt: {f}: {e}')
        bad += 1
    m = re.search(r'x:Class="([\w.]+)"', s)
    if not m:
        continue
    ns, cls = m.group(1).rsplit('.', 1)
    fields = []
    for tag, name in re.findall(r'<([\w:]+)\b[^<>]*?\bx:Name="(\w+)"', s, flags=re.S):
        if ':' in tag:
            t = 'global::Mail42.Views.' + tag.split(':')[1]
        else:
            place = next((p for p, tags in places.items() if tag in tags), 'Controls')
            t = f'global::Microsoft.UI.Xaml.{place}.{tag}'
        fields.append(f'    internal {t} {name} = null!;')
    out.append(f'namespace {ns} {{ partial class {cls} {{\n' + '\n'.join(fields) + '\n    public void InitializeComponent() {}\n}}\n')
    # Ereignisse aus dem XAML müssen im Code dahinter stehen.
    code = ''.join(open(c, encoding='utf-8').read() for c in glob.glob(f.rsplit('.xaml', 1)[0] + '*.cs'))
    for handler in set(re.findall(r'\b(?:Click|Toggled|Tapped|\w+Changed|LostFocus|Invoked|\w+Tapped|Pointer\w+|KeyDown|Drag\w+|QuerySubmitted|Opening|Loaded)="(\w+)"', s)):
        if not re.search(r'\b' + handler + r'\s*\(', code):
            print(f'Im Code fehlt die Methode {handler} aus {f}')
            bad += 1
open(target, 'w', encoding='utf-8').write('\n'.join(out))
sys.exit(1 if bad else 0)
PY
cd "$work"
dotnet restore -nologo -v q
dotnet build --no-restore -nologo -v q 2>&1 | grep -E "error (CS|MSB)" | sed 's/ \[.*//' | sort -u | tee "$work/errors.txt" || true
if grep -q "error CS" "$work/errors.txt"; then
    echo "Der C#-Code hat Fehler (siehe oben)."
    exit 1
fi
echo "C#-Code ist sauber (der Hinweis zu MakePri.exe ist erwartet)."
