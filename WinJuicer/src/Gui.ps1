# The window, in the spirit of Chris Titus' WinUtil: tabs, checkboxes,
# «recommended» buttons and toggles. It is only a front end: every change
# goes through the same engine and journal as the console, so everything done
# here can be undone there and the other way round.
#
# Anything slow (reading the hardware, the diagnosis, applying, listing apps)
# runs in a background runspace with its own copy of the module, and the
# window only draws what comes back. Long external jobs (winget, DISM, SFC)
# open their own console window.

$script:Gui = $null

# --- Pure pieces, testable without a screen ----------------------------------

$script:ResultMarks = @{
    Aplicado = '✓'; Deshecho = '↺'; YaEstaba = '='; Simulado = '…'; NoAplica = '–'; NadaQueDeshacer = '–'; Error = '✗'; NoSeMantuvo = '~'; Pendiente = '→'
}

function Format-JuicerResultsText {
    param([object[]]$Results)
    $notes = @{ YaEstaba = 'ya estaba así'; NoAplica = 'no aplica'; NadaQueDeshacer = 'nada que deshacer'; NoSeMantuvo = 'Windows no lo conservó'; Pendiente = 'al cerrar el juego' }
    $lines = New-Object System.Collections.ArrayList
    foreach ($r in $Results) {
        $line = '{0} {1}' -f $script:ResultMarks[[string]$r.Outcome], $r.Title
        if ($notes[[string]$r.Outcome]) { $line += " — $($notes[[string]$r.Outcome])" }
        [void]$lines.Add($line)
        if ($r.Message) { [void]$lines.Add("     $($r.Message)") }
        if ($r.Outcome -eq 'Simulado') { foreach ($c in @($r.Changes)) { [void]$lines.Add("     · $c") } }
    }
    $done = @($Results | Where-Object { $_.Outcome -in 'Aplicado', 'Deshecho', 'NoSeMantuvo' })
    foreach ($kind in 'Reinicio', 'Sesion', 'Explorador') {
        $need = @($done | Where-Object { $_.Reboot -eq $kind })
        if ($need.Count -gt 0) {
            [void]$lines.Add('')
            [void]$lines.Add(('{0}: {1}.' -f $script:RebootLabels[$kind], (($need | ForEach-Object { $_.Title }) -join ', ')))
        }
    }
    $lines -join "`n"
}

# Whether Text contains Query, ignoring case. Not -like: «[» typed in a
# search box would be an invalid wildcard pattern.
function Test-JuicerContains {
    param([string]$Text, [string]$Query)
    -not $Query -or ($Text -and $Text.IndexOf($Query, [StringComparison]::OrdinalIgnoreCase) -ge 0)
}

# Which catalog tweaks a selection button checks. Only what can still be
# applied: done or not-applicable ones stay unchecked.
function Get-JuicerSelection {
    param([string]$Mode, [object[]]$Tweaks, [hashtable]$States, [hashtable]$Advice)
    @(foreach ($t in $Tweaks) {
            $s = $States[$t.Id]
            if (-not ($s -and $s.State -in 'Pendiente', 'Parcial')) { continue }
            $take = switch ($Mode) {
                'Recomendado' { $Advice[$t.Id] -and $Advice[$t.Id].Verdict -eq 'Recomendado' -and $t.Level -ge 1 }
                'Seguro' { $t.Level -eq 1 }
                'Rendimiento' { $t.Level -ge 1 -and $t.Level -le 2 }
                'Extremo' { $t.Level -ge 1 }
                default { $false }
            }
            if ($take) { $t.Id }
        })
}

# What «Optimizar ahora» applies, and what Empezar counts as pending: the
# same list, or the card would promise what the button then does not do.
# What is recommended here, without the Extreme level: that one is chosen in
# Ajustes, knowing what it costs.
function Get-JuicerHomeSelection {
    param([object[]]$Tweaks, [hashtable]$States, [hashtable]$Advice)
    $level = @{}
    foreach ($t in $Tweaks) { $level[$t.Id] = [int]$t.Level }
    @(Get-JuicerSelection 'Recomendado' $Tweaks $States $Advice | Where-Object { $level[$_] -lt 3 })
}

# With nothing recommended left to apply, what can be said: that everything is in place, only if all of
# it could be read. @{ All; Text }.
function Get-JuicerGuiNothingLeft {
    param([object[]]$Tweaks, [hashtable]$States, [hashtable]$Advice)
    if ($Advice.Count -eq 0) { return @{ All = $false; Text = 'No se ha podido saber qué conviene a tu equipo. En Ajustes, con el «Modo avanzado», puedes elegirlo tú.' } }
    $unread = @($Tweaks | Where-Object {
            $_.Level -ge 1 -and $Advice[$_.Id] -and $Advice[$_.Id].Verdict -eq 'Recomendado' -and
            (-not $States[$_.Id] -or -not $States[$_.Id].State -or $States[$_.Id].State -eq 'Error')
        })
    if ($unread.Count -eq 0) { return @{ All = $true; Text = 'Ya tienes aplicado todo lo que conviene a tu equipo.' } }
    $what = $(if ($unread.Count -eq 1) { "«$($unread[0].Title)»" } else { "$($unread.Count) ajustes que convienen a tu equipo" })
    @{ All = $false; Text = "No se ha podido leer cómo está$(if ($unread.Count -gt 1) { 'n' }) ${what}. Abre Win Juicer otra vez para volver a mirarlo; lo demás ya está aplicado." }
}

# --- The window ------------------------------------------------------------------

$script:GuiXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Win Juicer" Width="1220" Height="800" MinWidth="960" MinHeight="620"
        WindowStartupLocation="CenterScreen" Background="#1B1B1F" Foreground="#E8E8E8"
        FontFamily="Segoe UI" FontSize="13">
  <Window.Resources>
    <!-- Where the keyboard is. It only shows while moving with the keyboard; the one Windows draws
         by itself is a black dotted line, which cannot be seen on a dark window. -->
    <Style x:Key="FocusRing">
      <Setter Property="Control.Template">
        <Setter.Value>
          <ControlTemplate><Rectangle Margin="-2" RadiusX="5" RadiusY="5" Stroke="#FFFFFF" StrokeThickness="2" SnapsToDevicePixels="True"/></ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- No shared style leaves a margin on the left: the title, the paragraph, the button and the box
         of a column start at the same place. A row docked to the right gives back the 6 px of its
         last button with Margin="0,0,-6,0". -->
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="#E8E8E8"/>
      <Setter Property="Background" Value="#33333C"/>
      <Setter Property="BorderBrush" Value="#46464F"/>
      <Setter Property="Padding" Value="12,6"/>
      <Setter Property="Margin" Value="0,3,6,3"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource FocusRing}"/>
      <Setter Property="ToolTipService.ShowDuration" Value="60000"/>
      <Setter Property="ToolTipService.ShowOnDisabled" Value="True"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="1" CornerRadius="4" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#F5B400"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Opacity" Value="0.75"/></Trigger>
              <!-- Off: only an outline, so that it is not taken for one of the grey ones that work. -->
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="Bd" Property="Background" Value="Transparent"/>
                <Setter TargetName="Bd" Property="BorderBrush" Value="#3A3A43"/>
                <Setter Property="Foreground" Value="#85858F"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="#F5B400"/>
      <Setter Property="Foreground" Value="#1B1B1F"/>
      <Setter Property="BorderBrush" Value="#F5B400"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Style.Triggers>
        <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="#FFC933"/></Trigger>
      </Style.Triggers>
    </Style>
    <!-- What is there and seldom used: underlined text, without the box of the ones that matter more. Off,
         it loses the line too, so the two are not told apart by their grey alone. -->
    <Style x:Key="Quiet" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Foreground" Value="#C8C8D0"/>
      <Setter Property="Padding" Value="0,6"/>
      <Setter Property="Margin" Value="0,3,16,3"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border Background="Transparent" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center">
                <ContentPresenter.Resources>
                  <Style TargetType="TextBlock">
                    <Setter Property="TextDecorations" Value="Underline"/>
                    <Style.Triggers><Trigger Property="IsEnabled" Value="False"><Setter Property="TextDecorations" Value="{x:Null}"/></Trigger></Style.Triggers>
                  </Style>
                </ContentPresenter.Resources>
              </ContentPresenter>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="#F5B400"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Foreground" Value="#90909B"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- Dark check boxes and option buttons: a white square on a dark window
         is the first thing the eye goes to. Underscores in a name stay
         underscores (no access keys). -->
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="#E8E8E8"/>
      <Setter Property="Margin" Value="0,3,8,3"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource FocusRing}"/>
      <Setter Property="ToolTipService.ShowDuration" Value="60000"/>
      <Setter Property="ToolTipService.ShowOnDisabled" Value="True"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Grid Background="Transparent">
              <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <Border x:Name="Box" Width="16" Height="16" CornerRadius="3" Background="#2A2A31" BorderBrush="#85858F" BorderThickness="1"
                      VerticalAlignment="{TemplateBinding VerticalContentAlignment}" Margin="0,1,0,1">
                <Path x:Name="Mark" Data="M 3,7 L 6,10 L 11,4" Stroke="#1B1B1F" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Visibility="Collapsed"/>
              </Border>
              <ContentPresenter Grid.Column="1" Margin="7,0,0,0" VerticalAlignment="{TemplateBinding VerticalContentAlignment}" RecognizesAccessKey="False"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="#F5B400"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Box" Property="Background" Value="#F5B400"/>
                <Setter TargetName="Box" Property="BorderBrush" Value="#F5B400"/>
                <Setter TargetName="Mark" Property="Visibility" Value="Visible"/>
              </Trigger>
              <!-- Only the box fades: what it says has to be read all the same. -->
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="Box" Property="Opacity" Value="0.4"/>
                <Setter Property="Foreground" Value="#9A9AA5"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- The boxes that do their work the moment they are clicked, drawn as what they are: a switch.
         Still a CheckBox, with its keys and its focus. Where the knob is and the tick say it; the colour
         only helps. -->
    <Style x:Key="Switch" TargetType="CheckBox" BasedOn="{StaticResource {x:Type CheckBox}}">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Grid Background="Transparent">
              <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <Border x:Name="Track" Width="34" Height="18" CornerRadius="9" Background="#2A2A31" BorderBrush="#85858F" BorderThickness="1"
                      VerticalAlignment="{TemplateBinding VerticalContentAlignment}" Margin="0,1,0,1">
                <Grid>
                  <Ellipse x:Name="Knob" Width="10" Height="10" Margin="3,0" HorizontalAlignment="Left" Fill="#9A9AA5"/>
                  <Path x:Name="Mark" Data="M 7,8 L 10,11 L 15,5" Stroke="#1B1B1F" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Visibility="Collapsed"/>
                </Grid>
              </Border>
              <ContentPresenter Grid.Column="1" Margin="7,0,0,0" VerticalAlignment="{TemplateBinding VerticalContentAlignment}" RecognizesAccessKey="False"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Track" Property="BorderBrush" Value="#F5B400"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Track" Property="Background" Value="#F5B400"/>
                <Setter TargetName="Track" Property="BorderBrush" Value="#F5B400"/>
                <Setter TargetName="Knob" Property="HorizontalAlignment" Value="Right"/>
                <Setter TargetName="Knob" Property="Fill" Value="#1B1B1F"/>
                <Setter TargetName="Mark" Property="Visibility" Value="Visible"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="Track" Property="Opacity" Value="0.4"/>
                <Setter Property="Foreground" Value="#9A9AA5"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- A tooltip that is only text is drawn by the ContentPresenter, as one line without end: the
         style that wraps it has to be where that presenter looks for it, inside the template. How long
         they stay is said by the style of each kind of control (Windows takes them away in 5 seconds). -->
    <Style TargetType="ToolTip">
      <Setter Property="Background" Value="#2A2A31"/>
      <Setter Property="Foreground" Value="#E8E8E8"/>
      <Setter Property="BorderBrush" Value="#5A5A66"/>
      <Setter Property="Padding" Value="10,8"/>
      <Setter Property="MaxWidth" Value="502"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ToolTip">
            <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" Padding="{TemplateBinding Padding}">
              <ContentPresenter>
                <ContentPresenter.Resources>
                  <Style TargetType="TextBlock"><Setter Property="TextWrapping" Value="Wrap"/></Style>
                </ContentPresenter.Resources>
              </ContentPresenter>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- The header's colour goes on the header alone: set on the TabItem, the
         whole tab's text would inherit the yellow of the selected one. -->
    <Style TargetType="TabItem">
      <Setter Property="Foreground" Value="#E8E8E8"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource FocusRing}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TabItem">
            <Border x:Name="Bd" Background="Transparent" Padding="10,7" Margin="0,0,1,0" CornerRadius="5,5,0,0" Cursor="Hand">
              <ContentPresenter x:Name="Hd" ContentSource="Header" HorizontalAlignment="Center" TextElement.Foreground="#9A9AA5"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Hd" Property="TextElement.Foreground" Value="#E8E8E8"/></Trigger>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#26262C"/>
                <Setter TargetName="Hd" Property="TextElement.Foreground" Value="#F5B400"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- The tabs in rows that stay put: if they do not fit, the last ones go
         to a second row instead of the chosen row jumping to the bottom. -->
    <Style TargetType="TabControl">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TabControl">
            <Grid KeyboardNavigation.TabNavigation="Local">
              <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
              <WrapPanel Grid.Row="0" IsItemsHost="True" KeyboardNavigation.TabIndex="1"/>
              <Border Grid.Row="1" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                      BorderThickness="{TemplateBinding BorderThickness}" Padding="{TemplateBinding Padding}" KeyboardNavigation.TabIndex="2">
                <ContentPresenter x:Name="PART_SelectedContentHost" ContentSource="SelectedContent"/>
              </Border>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- Dark scroll bars, text boxes and drop-down lists, like the rest. -->
    <Style x:Key="ScrollThumb" TargetType="Thumb">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Thumb">
            <Border x:Name="Bd" Background="#74747F" CornerRadius="3"/>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="#9A9AA5"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="ScrollPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Width" Value="10"/>
      <Setter Property="MinWidth" Value="10"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Grid Background="{TemplateBinding Background}">
              <Track x:Name="PART_Track" IsDirectionReversed="True" Focusable="False">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource ScrollThumb}" Margin="2"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Width" Value="Auto"/>
          <Setter Property="MinWidth" Value="0"/>
          <Setter Property="Height" Value="10"/>
          <Setter Property="MinHeight" Value="10"/>
          <Setter Property="Template">
            <Setter.Value>
              <ControlTemplate TargetType="ScrollBar">
                <Grid Background="{TemplateBinding Background}">
                  <Track x:Name="PART_Track" Focusable="False">
                    <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                    <Track.Thumb><Thumb Style="{StaticResource ScrollThumb}" Margin="2"/></Track.Thumb>
                    <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
                  </Track>
                </Grid>
              </ControlTemplate>
            </Setter.Value>
          </Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="#33333C"/>
      <Setter Property="Foreground" Value="#E8E8E8"/>
      <Setter Property="BorderBrush" Value="#46464F"/>
      <Setter Property="CaretBrush" Value="#E8E8E8"/>
      <Setter Property="SelectionBrush" Value="#F5B400"/>
      <Setter Property="Padding" Value="4,3"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="ToolTipService.ShowDuration" Value="60000"/>
      <Setter Property="ToolTipService.ShowOnDisabled" Value="True"/>
      <!-- WPF draws its own one with square corners and a blue edge. PART_ContentHost is where it writes. -->
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox">
            <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="4">
              <ScrollViewer x:Name="PART_ContentHost" Focusable="False" Padding="{TemplateBinding Padding}"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#F5B400"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#F5B400"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.5"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="ComboToggle" TargetType="ToggleButton">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ToggleButton">
            <Border x:Name="Bd" Background="#33333C" BorderBrush="#46464F" BorderThickness="1" CornerRadius="4">
              <Path HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,9,0" Data="M 0 0 L 4 4 L 8 0 Z" Fill="#9A9AA5"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#F5B400"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="#E8E8E8"/>
      <Setter Property="MinHeight" Value="28"/>
      <Setter Property="Margin" Value="0,3,6,3"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource FocusRing}"/>
      <Setter Property="ToolTipService.ShowDuration" Value="60000"/>
      <Setter Property="ToolTipService.ShowOnDisabled" Value="True"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBox">
            <Grid>
              <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False" ClickMode="Press"
                            IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
              <ContentPresenter IsHitTestVisible="False" Margin="9,3,26,3" VerticalAlignment="Center" HorizontalAlignment="Left"
                                Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}"/>
              <Popup x:Name="PART_Popup" Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True" Focusable="False">
                <Border Background="#2A2A31" BorderBrush="#46464F" BorderThickness="1" CornerRadius="4" Margin="0,2,0,0"
                        MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}" MaxHeight="{TemplateBinding MaxDropDownHeight}">
                  <ScrollViewer><ItemsPresenter KeyboardNavigation.DirectionalNavigation="Contained"/></ScrollViewer>
                </Border>
              </Popup>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="#E8E8E8"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBoxItem">
            <Border x:Name="Bd" Background="Transparent" Padding="9,5">
              <ContentPresenter/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Bd" Property="Background" Value="#3A3A44"/></Trigger>
              <Trigger Property="IsSelected" Value="True"><Setter Property="Foreground" Value="#F5B400"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Foreground" Value="#90909B"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="RadioButton">
      <Setter Property="Foreground" Value="#E8E8E8"/>
      <Setter Property="Margin" Value="0,4,8,4"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource FocusRing}"/>
      <Setter Property="ToolTipService.ShowDuration" Value="60000"/>
      <Setter Property="ToolTipService.ShowOnDisabled" Value="True"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Grid Background="Transparent">
              <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <Grid VerticalAlignment="{TemplateBinding VerticalContentAlignment}" Margin="0,1,0,1">
                <Ellipse x:Name="Ring" Width="16" Height="16" Fill="#2A2A31" Stroke="#85858F" StrokeThickness="1"/>
                <Ellipse x:Name="Dot" Width="8" Height="8" Fill="#F5B400" Visibility="Collapsed"/>
              </Grid>
              <ContentPresenter Grid.Column="1" Margin="7,0,0,0" VerticalAlignment="{TemplateBinding VerticalContentAlignment}" RecognizesAccessKey="False"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Ring" Property="Stroke" Value="#F5B400"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Ring" Property="Stroke" Value="#F5B400"/>
                <Setter TargetName="Dot" Property="Visibility" Value="Visible"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="Ring" Property="Opacity" Value="0.4"/>
                <Setter TargetName="Dot" Property="Opacity" Value="0.4"/>
                <Setter Property="Foreground" Value="#9A9AA5"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Field" TargetType="TextBox" BasedOn="{StaticResource {x:Type TextBox}}">
      <Setter Property="Margin" Value="0,3,6,3"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
    </Style>
    <!-- As wide as its column: the column has the width, not the card. -->
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="#1F1F25"/>
      <Setter Property="CornerRadius" Value="10"/>
      <Setter Property="Padding" Value="18,14"/>
      <Setter Property="Margin" Value="0,0,0,14"/>
    </Style>
    <Style x:Key="CardTitle" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#F5B400"/>
      <Setter Property="FontSize" Value="17"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Margin" Value="0,0,0,4"/>
    </Style>
    <Style x:Key="Tile" TargetType="Button">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource FocusRing}"/>
      <Setter Property="ToolTipService.ShowDuration" Value="60000"/>
      <Setter Property="ToolTipService.ShowOnDisabled" Value="True"/>
      <Setter Property="Margin" Value="5"/>
      <Setter Property="Foreground" Value="#E8E8E8"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="Transparent" BorderBrush="Transparent" BorderThickness="2" CornerRadius="9" Padding="2">
              <ContentPresenter/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#F5B400"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Note" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#9A9AA5"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
      <Setter Property="Margin" Value="0,2,0,6"/>
      <!-- A line of text longer than this is hard to follow back to the next one. -->
      <Setter Property="MaxWidth" Value="900"/>
      <Setter Property="HorizontalAlignment" Value="Left"/>
    </Style>
    <Style x:Key="Head" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#F5B400"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Margin" Value="0,12,0,4"/>
    </Style>
  </Window.Resources>

  <Grid>
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="*"/>
      <RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>

    <!-- The last one takes what is left and is cut if it does not fit; nothing else is. -->
    <DockPanel Grid.Row="0" Margin="12,12,12,8">
      <CheckBox x:Name="ChkAdvanced" Content="Modo avanzado" DockPanel.Dock="Right" VerticalAlignment="Center" Margin="18,0,0,0" FontSize="14" ToolTip="Para quien sabe lo que toca: añade las pestañas de ajustes uno a uno (con lo que cambia exactamente cada uno), programas de arranque, debloat, instalar programas, mantenimiento y ajuste fino. Se recuerda para la próxima vez."/>
      <TextBlock DockPanel.Dock="Left" Text="WIN JUICER" FontSize="24" FontWeight="Bold" Foreground="#F5B400" VerticalAlignment="Bottom"/>
      <TextBlock DockPanel.Dock="Left" Text="exprime Windows, sin humo y con vuelta atrás" FontSize="14" Foreground="#9A9AA5" VerticalAlignment="Bottom" Margin="12,0,0,3"/>
      <TextBlock x:Name="VersionNote" FontSize="12" Foreground="#90909B" VerticalAlignment="Bottom" HorizontalAlignment="Left" Margin="14,0,0,3" TextTrimming="CharacterEllipsis" ToolTipService.ShowDuration="60000"/>
    </DockPanel>

    <!-- A strip of its own: beside «Modo avanzado» it pushed its own buttons out of a narrow window. -->
    <Border x:Name="UpdatePanel" Grid.Row="1" Visibility="Collapsed" Background="#2A2410" BorderBrush="#7A5C00" BorderThickness="1" CornerRadius="6" Padding="13,4,7,4" Margin="12,0,12,10" ToolTipService.ShowDuration="60000">
      <DockPanel>
        <StackPanel Orientation="Horizontal" DockPanel.Dock="Right" VerticalAlignment="Center" Margin="12,0,-6,0">
          <Button x:Name="BtnUpdateNow" Content="Actualizar ahora" Style="{StaticResource Accent}" ToolTip="Abre PowerShell con la orden publicada (comprueba la huella SHA256 de lo que descarga) y cierra Win Juicer. Pregunta antes."/>
          <Button x:Name="BtnUpdateCopy" Content="Copiar la orden" ToolTip="Para actualizar a mano: cierra Win Juicer y pega la orden en PowerShell"/>
        </StackPanel>
        <TextBlock x:Name="UpdateNote" Foreground="#F0E0B0" TextWrapping="Wrap" VerticalAlignment="Center"/>
      </DockPanel>
    </Border>

    <TabControl x:Name="Tabs" Grid.Row="2" Margin="12,0,12,0" Background="#26262C" BorderThickness="0" Padding="0">

      <!-- The four of the simple mode first: turning on «Modo avanzado» adds the others after them and moves none. -->
      <TabItem Header="Empezar" x:Name="TabHome">
        <ScrollViewer x:Name="HomeScroll" VerticalScrollBarVisibility="Auto">
          <!-- The columns have the width, so every card of a column ends at the same place whatever it
               says. HomeSide goes beside the rest, or under it in a narrow window: Set-JuicerGuiHomeLayout. -->
          <Grid Margin="14,14,14,4">
            <Grid.ColumnDefinitions><ColumnDefinition Width="*" MaxWidth="900"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
            <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
            <StackPanel Grid.Row="0" Grid.ColumnSpan="2">
              <TextBlock Text="¿Qué quieres hacer?" FontSize="24" FontWeight="SemiBold" Foreground="#E8E8E8"/>
              <TextBlock x:Name="HomeHw" Style="{StaticResource Note}" FontSize="14" Margin="0,2,0,12" Text="Leyendo tu equipo…" ToolTipService.ShowDuration="60000"/>
              <!-- Only when Win Juicer runs elevated as another account than the one at the screen. -->
              <TextBlock x:Name="HomeUserWarning" Style="{StaticResource Note}" Foreground="#F5B400" Visibility="Collapsed" Margin="0,0,0,12"/>
            </StackPanel>
            <StackPanel x:Name="HomeMain" Grid.Row="1">
              <!-- How the last work that was asked for ended. It stays until it is closed or another one ends. -->
              <Border x:Name="HomeResult" Style="{StaticResource Card}" Visibility="Collapsed" BorderBrush="#4CC38A" BorderThickness="1">
                <StackPanel>
                  <TextBlock x:Name="HomeResultTitle" Style="{StaticResource CardTitle}" TextWrapping="Wrap"/>
                  <TextBlock x:Name="HomeResultText" Style="{StaticResource Note}" Foreground="#C8C8D0" Margin="0,0,0,8"/>
                  <TextBlock x:Name="HomeResultErrors" Style="{StaticResource Note}" Foreground="#FF8A80" Margin="0,0,0,8" Visibility="Collapsed"/>
                  <WrapPanel>
                    <Button x:Name="BtnHomeReboot" Content="Reiniciar…" Style="{StaticResource Accent}" ToolTip="Pregunta antes de reiniciar"/>
                    <Button x:Name="BtnHomeResultAll" Content="Ver todo" ToolTip="La lista completa de lo que se ha hecho"/>
                    <Button x:Name="BtnHomeResultClose" Content="Entendido" ToolTip="Quita este aviso"/>
                  </WrapPanel>
                </StackPanel>
              </Border>
              <!-- Only when Windows (a feature update, another tool) has undone something Win Juicer applied. -->
              <Border x:Name="DriftCard" Style="{StaticResource Card}" Visibility="Collapsed" BorderBrush="#F5B400" BorderThickness="1">
                <StackPanel>
                  <TextBlock x:Name="DriftTitle" Text="Qué ha cambiado" Style="{StaticResource CardTitle}"/>
                  <TextBlock x:Name="DriftNote" Style="{StaticResource Note}" Margin="0,0,0,4"/>
                  <TextBlock x:Name="DriftList" Style="{StaticResource Note}" Foreground="#E8E8E8" Margin="8,0,0,8"/>
                  <Button x:Name="BtnDriftReapply" Content="Volver a aplicarlos" Style="{StaticResource Accent}" HorizontalAlignment="Left" FontSize="14"/>
                </StackPanel>
              </Border>
              <!-- Once per version, and only for who had already used another one: Get-JuicerGuiNews. -->
              <Border x:Name="NewsCard" Style="{StaticResource Card}" Visibility="Collapsed">
                <StackPanel>
                  <TextBlock x:Name="NewsTitle" Style="{StaticResource CardTitle}" TextWrapping="Wrap"/>
                  <TextBlock x:Name="NewsText" Style="{StaticResource Note}" Foreground="#C8C8D0" Margin="0,0,0,8"/>
                  <WrapPanel>
                    <Button x:Name="BtnNewsAll" Content="Ver todas" ToolTip="La lista completa de lo que trae esta versión"/>
                    <Button x:Name="BtnNewsClose" Content="Entendido" ToolTip="Quita este aviso. No vuelve a salir hasta que haya otra versión"/>
                  </WrapPanel>
                </StackPanel>
              </Border>
              <!-- Two by two, the same size, each button at the foot of its card. The last column's gap
                   goes over the edge, so the cards end where the rest does. -->
              <UniformGrid x:Name="HomeCards" Columns="2" Margin="0,0,-14,0">
                <Border Style="{StaticResource Card}" Margin="0,0,14,14">
                  <DockPanel>
                    <TextBlock DockPanel.Dock="Top" Text="Optimizar Windows" Style="{StaticResource CardTitle}"/>
                    <Button DockPanel.Dock="Bottom" x:Name="BtnHomeOptimize" Content="Optimizar ahora" Style="{StaticResource Accent}" HorizontalAlignment="Left" FontSize="14"/>
                    <!-- In place of the note while «Optimizar ahora» works: how far it is, where it was asked for. -->
                    <StackPanel x:Name="HomeRun" DockPanel.Dock="Top" Visibility="Collapsed" Margin="0,0,0,10">
                      <TextBlock x:Name="HomeRunText" Foreground="#E8E8E8" TextWrapping="Wrap" MinHeight="35" Margin="0,0,0,6"/>
                      <ProgressBar x:Name="HomeRunBar" Height="6" Foreground="#F5B400" Background="#33333C" BorderThickness="0"/>
                    </StackPanel>
                    <TextBlock x:Name="HomeOptimizeNote" Style="{StaticResource Note}" Margin="0,0,0,10" Text="Sólo lo que conviene a tu equipo. Antes intenta crear un punto de restauración, y cada ajuste se puede deshacer."/>
                  </DockPanel>
                </Border>
                <Border Style="{StaticResource Card}" Margin="0,0,14,14">
                  <DockPanel>
                    <TextBlock DockPanel.Dock="Top" Text="Mis juegos" Style="{StaticResource CardTitle}"/>
                    <Button DockPanel.Dock="Bottom" x:Name="BtnHomeGames" Content="Ver mis juegos" HorizontalAlignment="Left" FontSize="14"/>
                    <TextBlock x:Name="HomeGamesNote" Style="{StaticResource Note}" Margin="0,0,0,10" Text="Encuentra tus juegos y les pone un ritmo de fotogramas a la medida de tu monitor: más estable y con poca latencia."/>
                  </DockPanel>
                </Border>
                <Border Style="{StaticResource Card}" Margin="0,0,14,14">
                  <DockPanel>
                    <TextBlock DockPanel.Dock="Top" Text="Revisar mi PC" Style="{StaticResource CardTitle}"/>
                    <Button DockPanel.Dock="Bottom" x:Name="BtnHomeAudit" Content="Ver el diagnóstico" HorizontalAlignment="Left" FontSize="14"/>
                    <TextBlock x:Name="HomeAuditNote" Style="{StaticResource Note}" Margin="0,0,0,10" Text="Busca lo que frena tu equipo: BIOS, memoria, drivers, discos y frenazos del procesador, y te dice cómo arreglarlo."/>
                  </DockPanel>
                </Border>
                <Border Style="{StaticResource Card}" Margin="0,0,14,14">
                  <DockPanel>
                    <TextBlock DockPanel.Dock="Top" Text="Deshacer" Style="{StaticResource CardTitle}"/>
                    <Button DockPanel.Dock="Bottom" x:Name="BtnHomeUndo" Content="Deshacer todo" HorizontalAlignment="Left" FontSize="14"/>
                    <TextBlock x:Name="HomeUndoNote" Style="{StaticResource Note}" Margin="0,0,0,10" Text="¿Algo no te convence? Los ajustes se pueden deshacer; la protección contra contenido adulto y el Mantenimiento, no."/>
                  </DockPanel>
                </Border>
              </UniformGrid>
            </StackPanel>
            <StackPanel x:Name="HomeSide" Grid.Row="2">
              <!-- Read only: what matters for a game, in one glance. Unknown things are left out. -->
              <Border x:Name="ReadyCard" Style="{StaticResource Card}" Visibility="Collapsed">
                <StackPanel>
                  <TextBlock x:Name="ReadyTitle" Text="Listo para jugar" Style="{StaticResource CardTitle}"/>
                  <StackPanel x:Name="ReadyPanel"/>
                </StackPanel>
              </Border>
              <!-- Optional and for good: once on, there is no button to turn it off,
                   and its level and its list of blocked sites only grow. -->
              <Border x:Name="ShieldCard" Style="{StaticResource Card}">
                <StackPanel>
                  <TextBlock x:Name="ShieldTitle" Text="Protección contra contenido adulto" Style="{StaticResource CardTitle}" TextWrapping="Wrap"/>
                  <TextBlock x:Name="ShieldNote" Style="{StaticResource Note}" Margin="0,0,0,8" Text="Bloquea el porno en todo el equipo, en cualquier navegador, app o juego, y cierra los atajos para saltárselo. La estricta, la recomendada si es para dejarlo, también cierra proxies, VPN y Reddit y quita las ventanas privadas. Opcional, y para siempre: una vez activada no se puede desactivar."/>
                  <WrapPanel x:Name="ShieldOffPanel">
                    <Button x:Name="BtnShieldOn" Content="Activar la estricta (recomendada)…" Style="{StaticResource Accent}" FontSize="14"/>
                    <Button x:Name="BtnShieldOnSoft" Content="Activar la equilibrada…" FontSize="14"/>
                  </WrapPanel>
                  <StackPanel x:Name="ShieldOnPanel" Visibility="Collapsed">
                    <WrapPanel>
                      <Button x:Name="BtnShieldUp" Content="Pasar a la estricta…" Style="{StaticResource Accent}"/>
                      <Button x:Name="BtnShieldX" Content="Bloquear X (Twitter)…"/>
                      <Button x:Name="BtnShieldReddit" Content="Bloquear Reddit…"/>
                      <Button x:Name="BtnShieldTumblr" Content="Bloquear Tumblr…"/>
                      <Button x:Name="BtnShieldCheck" Content="Comprobar que funciona"/>
                    </WrapPanel>
                    <TextBlock Text="Bloquear otra web:" Foreground="#9A9AA5" Margin="0,8,0,1"/>
                    <Grid>
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*" MaxWidth="320"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <TextBox x:Name="ShieldWeb" Style="{StaticResource Field}" AutomationProperties.Name="Otra web que bloquear" ToolTip="Una web que bloquear en todo el equipo, para siempre: ejemplo.com, o un enlace. Se bloquean ese nombre y su www; si usa otras direcciones, añádelas también."/>
                      <Button x:Name="BtnShieldBlock" Grid.Column="1" Content="Bloquear para siempre…" Margin="0,3,0,3"/>
                    </Grid>
                    <TextBlock x:Name="ShieldBlocked" Style="{StaticResource Note}" Margin="0,6,0,0"/>
                  </StackPanel>
                </StackPanel>
              </Border>
            </StackPanel>
            <TextBlock Grid.Row="3" Grid.ColumnSpan="2" Style="{StaticResource Note}" Margin="0,0,0,10" Text="¿Sabes lo que haces? Activa «Modo avanzado», arriba a la derecha: podrás elegir una a una las optimizaciones, ver qué cambia exactamente cada una, guardar tu selección y usar el resto de herramientas."/>
          </Grid>
        </ScrollViewer>
      </TabItem>

      <TabItem Header="Equipo" x:Name="TabEquipo">
        <Grid Margin="14,10,14,10">
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
          <WrapPanel Grid.Row="0">
            <Button x:Name="BtnAuditRecommended" Content="Aplicar lo recomendado para este equipo" Style="{StaticResource Accent}"/>
            <Button x:Name="BtnMeasure" Content="Medir antes y después" ToolTip="Arranque, procesos, servicios, memoria y espacio, comparados con la primera medida"/>
            <Button x:Name="BtnMeasureReset" Content="Nueva medida inicial" ToolTip="Empieza la comparación desde ahora"/>
            <Button x:Name="BtnConnection" Content="Probar mi conexión" ToolTip="Mide el retraso, la variación y los cortes hasta tu router y hasta internet, para saber si el problema empieza en casa o fuera. Unos 15 segundos. Antes dice con quién contacta."/>
            <Button x:Name="BtnAuditSave" Content="Guardar informe"/>
            <Button x:Name="BtnAudit" Content="Analizar de nuevo"/>
          </WrapPanel>
          <TextBlock Grid.Row="1" Style="{StaticResource Note}" Text="Diagnóstico completo: hardware, BIOS y microcódigo, overclock y estabilidad, gráfica, discos y red. No cambia nada. Lo que necesita la BIOS o un cable no lo arregla ningún programa: cada aviso dice dónde se arregla."/>
          <ScrollViewer x:Name="AuditScroll" Grid.Row="2" VerticalScrollBarVisibility="Auto">
            <Grid>
              <Grid.ColumnDefinitions><ColumnDefinition Width="*" MaxWidth="1180"/></Grid.ColumnDefinitions>
              <StackPanel x:Name="AuditPanel" Margin="0,2,8,0"/>
            </Grid>
          </ScrollViewer>
        </Grid>
      </TabItem>

      <TabItem Header="Juegos" x:Name="TabJuegos">
        <Grid>
          <Grid x:Name="GalleryPage" Margin="14,10,14,10">
            <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
            <DockPanel Grid.Row="0">
              <StackPanel Orientation="Horizontal" DockPanel.Dock="Right" VerticalAlignment="Center" Margin="12,0,-6,0">
                <TextBlock Text="Buscar:" VerticalAlignment="Center" Foreground="#9A9AA5" Margin="0,0,6,0"/>
                <TextBox x:Name="GameSearch" Style="{StaticResource Field}" Width="190" Margin="0,3,12,3" AutomationProperties.Name="Buscar un juego" ToolTip="Buscar un juego por su nombre (Ctrl+F)"/>
                <Button x:Name="BtnGamesOptimize" Content="Optimizar todos" Style="{StaticResource Accent}" VerticalAlignment="Center" FontSize="14" ToolTip="A cada juego, el frame pacer a la medida de tu monitor y, si tienes dos gráficas, la potente. Se aplica solo cada vez que abres el juego."/>
                <Button x:Name="BtnGamesAdd" Content="Añadir un juego…" VerticalAlignment="Center" ToolTip="Si un juego no aparece, elige su .exe"/>
                <Button x:Name="BtnGamesRefresh" Content="Volver a buscar" VerticalAlignment="Center"/>
              </StackPanel>
              <TextBlock Text="Tus juegos" FontSize="20" FontWeight="SemiBold" Foreground="#E8E8E8" VerticalAlignment="Center"/>
            </DockPanel>
            <TextBlock x:Name="GamesNote" Grid.Row="1" Style="{StaticResource Note}" Text="Buscando los juegos de Steam, Epic, GOG, Xbox, EA, Ubisoft, Battle.net, Riot…"/>
            <!-- All of it scrolls together: the panel open in advanced mode is taller than a small window. 9 px to
                 the left, which is what a tile leaves around its cover: the covers line up with the title,
                 and the edge a tile shows under the mouse is not cut. -->
            <ScrollViewer x:Name="GalleryScroll" Grid.Row="2" Margin="-9,0,0,0" VerticalScrollBarVisibility="Auto">
              <StackPanel>
                <StackPanel Margin="9,0,8,0">
                  <StackPanel x:Name="SafetyAlerts"/>
                  <StackPanel x:Name="PacerAlerts"/>
                  <WrapPanel>
                    <CheckBox x:Name="ChkUpkeep" Style="{StaticResource Switch}" Content="Optimizar automáticamente los juegos que instale" VerticalAlignment="Center" IsEnabled="False" ToolTip="Al iniciar sesión, sin abrir Win Juicer: optimiza los juegos nuevos y recalcula el frame pacer si cambias de monitor. Copia Win Juicer a Program Files (sólo administradores pueden cambiarlo) y crea una tarea de inicio de sesión; apágalo para quitar las dos cosas (la copia se queda si la protección contra contenido adulto la usa)."/>
                    <Button x:Name="BtnPacerOptions" Content="Mi pantalla y el frame pacer…" Margin="10,3,6,3"/>
                    <Button x:Name="BtnGamesShowHidden" Content="Mostrar ocultos" Visibility="Collapsed" ToolTip="Lo que marcaste como «no es un juego». Ocultar no borra nada ni toca lo que Win Juicer haya puesto"/>
                  </WrapPanel>
                  <Border x:Name="PacerOptions" Visibility="Collapsed" Background="#1F1F25" CornerRadius="6" Padding="12,6,12,10" Margin="0,4,0,6">
                    <StackPanel>
                      <TextBlock x:Name="LimitNote" Style="{StaticResource Note}" Text="Leyendo tu pantalla y el motor del frame pacer…"/>
                      <!-- A label and a short line each: Show-JuicerGuiLimiter fills them in. -->
                      <Grid>
                        <Grid.ColumnDefinitions><ColumnDefinition Width="160"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
                        <TextBlock Grid.Row="0" Text="Cómo usas tu monitor" Foreground="#9A9AA5" Margin="0,9,0,0"/>
                        <WrapPanel Grid.Row="0" Grid.Column="1">
                          <ComboBox x:Name="MonitorMode" Width="430" AutomationProperties.Name="Cómo usas tu monitor" ToolTip="El monitor no dice si tienes ELMB, DyAc o similar encendido: dilo aquí y el ritmo se ajusta"/>
                        </WrapPanel>
                        <TextBlock Grid.Row="1" Text="Tu monitor es OLED" Foreground="#9A9AA5" Margin="0,9,0,0"/>
                        <WrapPanel Grid.Row="1" Grid.Column="1">
                          <ComboBox x:Name="MonitorOled" Width="290" AutomationProperties.Name="Tu monitor es OLED" IsEnabled="False" ToolTip="Win Juicer lo sabe por el nombre del monitor. Si con el tuyo se equivoca, dilo aquí: cambian los consejos sobre tu monitor, en Equipo.">
                            <ComboBoxItem Content="Automático, por su nombre" Tag="Auto"/>
                            <ComboBoxItem Content="Sí" Tag="Si"/>
                            <ComboBoxItem Content="No" Tag="No"/>
                          </ComboBox>
                        </WrapPanel>
                        <TextBlock Grid.Row="2" Text="Tu pantalla" Foreground="#9A9AA5" Margin="0,3"/>
                        <TextBlock x:Name="PacerScreen" Grid.Row="2" Grid.Column="1" TextWrapping="Wrap" Margin="0,3"/>
                        <TextBlock Grid.Row="3" Text="Motor" Foreground="#9A9AA5" Margin="0,9,0,0"/>
                        <StackPanel Grid.Row="3" Grid.Column="1">
                          <WrapPanel>
                            <ComboBox x:Name="PacerEngine" Width="290" AutomationProperties.Name="Motor del frame pacer" IsEnabled="False" ToolTip="Con estrobo, RivaTuner admite décimas y puede ir justo por debajo del refresco real; el driver de NVIDIA, sólo números enteros">
                              <ComboBoxItem Content="Automático (el driver si hay NVIDIA)" Tag="Auto"/>
                              <ComboBoxItem Content="Driver de NVIDIA" Tag="nvidia"/>
                              <ComboBoxItem Content="RivaTuner (admite décimas)" Tag="rtss"/>
                            </ComboBox>
                            <Button x:Name="BtnPacerInstallRtss" Content="Instalar RivaTuner (gratis)" Visibility="Collapsed" ToolTip="El motor del frame pacer sin gráfica NVIDIA y, con estrobo, el que admite décimas. Se instala con winget en su propia ventana."/>
                          </WrapPanel>
                          <TextBlock x:Name="PacerEngineNote" TextWrapping="Wrap" Margin="0,0,0,3" ToolTipService.ShowDuration="60000"/>
                        </StackPanel>
                        <TextBlock x:Name="PacerRateLabel" Grid.Row="4" Text="Ritmo recomendado" Foreground="#9A9AA5" Margin="0,3"/>
                        <TextBlock x:Name="PacerRate" Grid.Row="4" Grid.Column="1" FontWeight="SemiBold" TextWrapping="Wrap" Margin="0,3"/>
                        <TextBlock x:Name="PacerWhyLabel" Grid.Row="5" Text="Por qué" Foreground="#9A9AA5" Margin="0,3"/>
                        <TextBlock x:Name="PacerWhy" Grid.Row="5" Grid.Column="1" TextWrapping="Wrap" Margin="0,3" MaxWidth="740" HorizontalAlignment="Left" ToolTipService.ShowDuration="60000"/>
                      </Grid>
                      <StackPanel x:Name="PacerPanel"/>
                      <!-- What is seldom needed, and looks it. -->
                      <WrapPanel Margin="0,4,0,0">
                        <Button x:Name="BtnLimitRecalc" Content="Recalcular los ritmos" Margin="0,3,16,3"/>
                        <Button x:Name="BtnPacerForget" Content="Olvidar calibraciones" Style="{StaticResource Quiet}" IsEnabled="False"/>
                        <Button x:Name="BtnNvRestore" Content="Restaurar perfiles de NVIDIA…" Style="{StaticResource Quiet}" ToolTip="Pone la copia de los perfiles del driver que Win Juicer hizo antes de su primer cambio en ellos. Sustituye TODOS los ajustes de perfiles de NVIDIA por los de la copia."/>
                      </WrapPanel>
                      <StackPanel x:Name="AdvancedGames">
                        <TextBlock Text="Medir cualquier juego" Style="{StaticResource Head}"/>
                        <TextBlock Style="{StaticResource Note}" Text="Mide el juego que tengas delante mientras dura la medida, aunque no esté en la galería."/>
                        <WrapPanel>
                          <ComboBox x:Name="FrameSeconds" Width="130" AutomationProperties.Name="Cuánto dura la medida" SelectedIndex="1">
                            <ComboBoxItem Content="30 segundos" Tag="30"/>
                            <ComboBoxItem Content="60 segundos" Tag="60"/>
                            <ComboBoxItem Content="120 segundos" Tag="120"/>
                          </ComboBox>
                          <Button x:Name="BtnFrameMeasure" Content="Medir (empieza en 10 s)"/>
                        </WrapPanel>
                        <StackPanel x:Name="FramePanel"/>
                        <TextBlock Text="Exclusiones de Microsoft Defender (nivel Extremo)" Style="{StaticResource Head}"/>
                        <TextBlock Style="{StaticResource Note}" Text="Lo que más acorta las cargas de todo lo que Win Juicer puede tocar: Defender deja de analizar los archivos de esas carpetas al abrirse. A cambio, un archivo malicioso dentro de ellas no se detectaría al abrirse. Las tiendas verifican lo que descargan; los mods y lo que copies a mano, no."/>
                        <StackPanel x:Name="LibPanel"/>
                        <WrapPanel>
                          <Button x:Name="BtnLibAdd" Content="Excluir las seleccionadas"/>
                          <Button x:Name="BtnLibFolder" Content="Añadir otra carpeta…"/>
                          <Button x:Name="BtnLibRefresh" Content="Volver a buscar"/>
                        </WrapPanel>
                      </StackPanel>
                    </StackPanel>
                  </Border>
                </StackPanel>
                <TextBlock x:Name="GameSearchNone" Style="{StaticResource Note}" FontSize="14" Margin="9,14,0,4" Visibility="Collapsed"/>
                <StackPanel x:Name="GalleryPanel" Margin="0,2,8,8"/>
              </StackPanel>
            </ScrollViewer>
          </Grid>

          <Grid x:Name="GamePage" Visibility="Collapsed" Margin="14,10,14,10">
            <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
            <Button x:Name="BtnGameBack" Grid.Row="0" Content="← Todos los juegos" HorizontalAlignment="Left"/>
            <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto">
              <Grid Margin="0,10,8,10">
                <Grid.ColumnDefinitions><ColumnDefinition Width="250"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <StackPanel Grid.Column="0">
                  <Border x:Name="GameCover" Width="230" Height="345" CornerRadius="8" Background="#1F1F25" HorizontalAlignment="Left" ClipToBounds="True"/>
                  <TextBlock x:Name="GameExe" Style="{StaticResource Note}" Margin="0,8,12,2" TextTrimming="CharacterEllipsis" ToolTipService.ShowDuration="60000"/>
                  <Button x:Name="BtnGameExe" Content="Cambiar .exe…" HorizontalAlignment="Left" ToolTip="Si el frame pacer no actúa, puede que el .exe no sea el que se ejecuta de verdad (no el lanzador)"/>
                  <Button x:Name="BtnGameHide" Content="No es un juego: ocultar" HorizontalAlignment="Left" ToolTip="Lo saca de la galería y de «Optimizar todos». No borra nada; se puede volver a mostrar"/>
                </StackPanel>
                <StackPanel Grid.Column="1" Margin="10,0,0,0">
                  <TextBlock x:Name="GameTitle" FontSize="26" FontWeight="SemiBold" TextWrapping="Wrap"/>
                  <TextBlock x:Name="GameStatus" Style="{StaticResource Note}" FontSize="14"/>
                  <WrapPanel Margin="0,4,0,0">
                    <Button x:Name="BtnGameOptimize" Content="Optimizar este juego" Style="{StaticResource Accent}" FontSize="14" ToolTip="El frame pacer a la medida de tu monitor y, si tienes dos gráficas, la potente"/>
                    <Button x:Name="BtnGameClear" Content="Quitar lo de Win Juicer"/>
                  </WrapPanel>
                  <Border x:Name="GameNotice" Visibility="Collapsed" Background="#2A2410" BorderBrush="#7A5C00" BorderThickness="1" CornerRadius="6" Padding="12,8" Margin="0,8,0,2">
                    <TextBlock x:Name="GameNoticeText" TextWrapping="Wrap" Foreground="#F0E0B0"/>
                  </Border>

                  <Border x:Name="GameIntro" Visibility="Collapsed" Background="#1B2630" BorderBrush="#2F5D7A" BorderThickness="1" CornerRadius="6" Padding="12,8" Margin="0,8,0,2">
                    <StackPanel>
                      <TextBlock x:Name="GameIntroText" TextWrapping="Wrap" Foreground="#CFE3F0"/>
                      <Button x:Name="BtnGameIntroClose" Content="Entendido" HorizontalAlignment="Left" Margin="0,8,0,0"/>
                    </StackPanel>
                  </Border>

                  <TextBlock Text="Frame pacer" Style="{StaticResource Head}" FontSize="16"/>
                  <TextBlock x:Name="GamePacerNote" Style="{StaticResource Note}"/>
                  <TextBlock x:Name="GameEffectiveText" Style="{StaticResource Note}" Visibility="Collapsed" Foreground="#F0E0B0"/>
                  <TextBlock x:Name="GameAppliedText" Style="{StaticResource Note}" Visibility="Collapsed"/>
                  <CheckBox x:Name="GamePacerOn" Style="{StaticResource Switch}" Content="Activado en este juego" FontSize="14"/>
                  <Button x:Name="BtnGameInstallRtss" Content="Instalar RivaTuner (gratis)" HorizontalAlignment="Left" Visibility="Collapsed"/>
                  <!-- Under the text of the switch, not under its knob: 34 + 7. -->
                  <StackPanel x:Name="GamePacerBox" Margin="41,2,0,0">
                    <CheckBox x:Name="GamePrudent" Style="{StaticResource Switch}" Content="Modo prudente: sólo el límite de FPS" Margin="0,6,8,0" ToolTip="Para un juego que se congela o se cierra: el frame pacer marca sólo el ritmo y deja la sincronización vertical y la cola de fotogramas como las ponga el juego. Si un juego empieza a fallar en las dos semanas siguientes a optimizarlo, Win Juicer le quita los cambios y deja esto marcado para la próxima vez."/>
                    <TextBlock Text="¿Qué prefieres?" Foreground="#9A9AA5" Margin="0,8,0,2"/>
                    <RadioButton x:Name="GameFluidez" GroupName="GamePriority" AutomationProperties.Name="Fluidez" VerticalContentAlignment="Top">
                      <StackPanel>
                        <TextBlock Text="Fluidez" FontWeight="SemiBold"/>
                        <TextBlock Text="El ritmo más estable posible, con menos altibajos. Lo mejor para la mayoría de juegos." Foreground="#9A9AA5" TextWrapping="Wrap"/>
                      </StackPanel>
                    </RadioButton>
                    <RadioButton x:Name="GameLatencia" GroupName="GamePriority" AutomationProperties.Name="Latencia mínima" VerticalContentAlignment="Top">
                      <StackPanel>
                        <TextBlock Text="Latencia mínima" FontWeight="SemiBold"/>
                        <TextBlock x:Name="GameLatenciaNote" Text="Para juegos competitivos. Al calibrar, si tu PC da para el doble de tus Hz o más, sube ahí: cada fotograma llega antes a la pantalla." Foreground="#9A9AA5" TextWrapping="Wrap"/>
                      </StackPanel>
                    </RadioButton>
                    <TextBlock Text="Ritmo" Foreground="#9A9AA5" Margin="0,10,0,2"/>
                    <RadioButton x:Name="GameRateAuto" GroupName="GameRate">
                      <TextBlock x:Name="GameRateAutoText" Text="Automático, para tu pantalla"/>
                    </RadioButton>
                    <Button x:Name="BtnGameWhy" Content="¿Por qué este número?" HorizontalAlignment="Left" Margin="23,0,0,3" ToolTip="Cómo se ha calculado el ritmo automático de este juego"/>
                    <TextBlock x:Name="GameWhyText" Style="{StaticResource Note}" Visibility="Collapsed" Margin="23,0,0,6"/>
                    <StackPanel Orientation="Horizontal">
                      <RadioButton x:Name="GameRateManual" GroupName="GameRate" Content="Elegido por mí:"/>
                      <TextBox x:Name="GameFps" Style="{StaticResource Field}" Width="64" AutomationProperties.Name="FPS elegidos por mí"/>
                      <TextBlock Text="FPS" VerticalAlignment="Center" Foreground="#9A9AA5" Margin="0,0,8,0"/>
                      <Button x:Name="BtnGameFpsSet" Content="Usar"/>
                    </StackPanel>
                    <TextBlock x:Name="GameFpsHint" Style="{StaticResource Note}" Foreground="#F5B400" Margin="23,0,0,4" Visibility="Collapsed" Text="Sin aplicar todavía: escribe los FPS y pulsa «Usar» o Intro."/>
                    <TextBlock x:Name="GameCalibAge" Style="{StaticResource Note}" Visibility="Collapsed"/>
                  </StackPanel>

                  <TextBlock Text="Más rendimiento" Style="{StaticResource Head}" FontSize="16"/>
                  <CheckBox x:Name="GameGpuOn" Style="{StaticResource Switch}" Content="Usar siempre la gráfica potente"/>
                  <CheckBox x:Name="GamePrioOn" Style="{StaticResource Switch}" Content="Darle prioridad por encima de lo normal en el procesador" ToolTip="Ayuda si otros programas compiten por el procesador mientras juegas. No «alta»: con alta el equipo puede congelarse"/>

                  <TextBlock Text="Medir y calibrar" Style="{StaticResource Head}" FontSize="16"/>
                  <TextBlock Style="{StaticResource Note}" Text="Medir te dice FPS, tirones, latencia y qué limita, y lo compara con la medida anterior."/>
                  <TextBlock x:Name="GameCalNote" Style="{StaticResource Note}" Text="Calibrar mide y te propone un ritmo. Hasta que aceptes, no se cambia nada."/>
                  <WrapPanel>
                    <TextBlock Text="Duración:" VerticalAlignment="Center" Foreground="#9A9AA5" Margin="0,0,6,0"/>
                    <ComboBox x:Name="GameCalSeconds" Width="120" AutomationProperties.Name="Cuánto dura la medida" SelectedIndex="0" ToolTip="Cuánto dura la medida, al medir y al calibrar: más tiempo, más fiable">
                      <ComboBoxItem Content="60 segundos" Tag="60"/>
                      <ComboBoxItem Content="90 segundos" Tag="90"/>
                      <ComboBoxItem Content="120 segundos" Tag="120"/>
                    </ComboBox>
                  </WrapPanel>
                  <WrapPanel>
                    <Button x:Name="BtnGameMeasure" Content="Medir este juego (empieza en 10 s)"/>
                    <Button x:Name="BtnGameCalibrate" Content="Calibrar (empieza en 10 s)" ToolTip="Mide el juego con su ritmo y te propone el que sostiene de verdad: bajarlo si no llega o si la gráfica va al límite, subirlo si sobra margen"/>
                    <Button x:Name="BtnGameVerify" Content="Verificar (45 s)" Visibility="Collapsed" ToolTip="Mide el juego 45 s con el ritmo ya aplicado y comprueba que lo sostiene. Si no llega, te propone bajarlo otro poco; si era una subida y no se confirma, se vuelve al ritmo de antes"/>
                  </WrapPanel>
                  <StackPanel x:Name="GameMeasurePanel"/>

                  <TextBlock Text="Cómo ha ido este juego" Style="{StaticResource Head}" FontSize="16"/>
                  <Grid>
                    <Grid.ColumnDefinitions><ColumnDefinition Width="*" MaxWidth="900"/></Grid.ColumnDefinitions>
                    <Border x:Name="GameTrendBox" Visibility="Collapsed" Background="#1F1F25" CornerRadius="6" Padding="12,8" Margin="0,3,0,6">
                      <StackPanel>
                        <WrapPanel x:Name="GameTrendLegend" Margin="0,0,0,4"/>
                        <!-- Drawn again at every width it gets: Show-JuicerGuiTrend. -->
                        <Canvas x:Name="GameTrendChart" Height="180" AutomationProperties.Name="Gráfica de las medidas de este juego; lo mismo va escrito debajo"/>
                      </StackPanel>
                    </Border>
                  </Grid>
                  <TextBlock x:Name="GameTrendText" Style="{StaticResource Note}"/>

                  <TextBlock Text="Dentro del juego" Style="{StaticResource Head}" FontSize="16"/>
                  <TextBlock Style="{StaticResource Note}" Text="Lo que Win Juicer no puede cambiar desde fuera: qué poner en las opciones del juego, para tu gráfica y tu monitor."/>
                  <StackPanel x:Name="GameTipsPanel"/>
                </StackPanel>
              </Grid>
            </ScrollViewer>
          </Grid>
        </Grid>
      </TabItem>

      <TabItem Header="Deshacer" x:Name="TabDeshacer">
        <Grid Margin="14,10,14,10">
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
          <WrapPanel Grid.Row="0">
            <Button x:Name="BtnUndoChecked" Content="Deshacer seleccionados" Style="{StaticResource Accent}"/>
            <Button x:Name="BtnUndoAll" Content="Deshacer todo"/>
          </WrapPanel>
          <TextBlock x:Name="UndoNote" Grid.Row="1" Style="{StaticResource Note}"/>
          <ScrollViewer Grid.Row="2" VerticalScrollBarVisibility="Auto">
            <StackPanel x:Name="UndoPanel" Margin="0,0,8,0"/>
          </ScrollViewer>
          <!-- Always at the foot, and the least visible thing here: it is for once at most. -->
          <Border Grid.Row="3" BorderBrush="#33333C" BorderThickness="0,1,0,0" Margin="0,8,0,0" Padding="0,6,0,0">
            <WrapPanel>
              <Button x:Name="BtnRemoveJuicer" Content="Quitar Win Juicer de este PC…" Style="{StaticResource Quiet}" ToolTip="Deshace todos tus cambios y, si todo vuelve a su sitio, borra lo de Win Juicer. Antes te enseña qué se va y qué se queda, y pregunta."/>
              <CheckBox x:Name="ChkKeepRecords" Content="Conservar el diario y el registro" Foreground="#9A9AA5" VerticalAlignment="Center" ToolTip="Sólo cuenta al quitar Win Juicer: deja en su carpeta de datos la lista de lo que se cambió (el diario) y lo que se ha ido haciendo (el registro). El resto de sus datos se borra."/>
            </WrapPanel>
          </Border>
        </Grid>
      </TabItem>

      <TabItem Header="Ajustes" x:Name="TabAjustes" Margin="14,0,0,0">
        <Grid Margin="14,10,14,10">
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
          <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="360"/></Grid.ColumnDefinitions>
          <WrapPanel Grid.Row="0" Grid.ColumnSpan="2">
            <TextBlock Text="Seleccionar:" VerticalAlignment="Center" Margin="0,0,8,0" Foreground="#9A9AA5"/>
            <Button x:Name="BtnSelRecomendado" Content="Para este equipo" Style="{StaticResource Accent}" ToolTip="Lo que conviene a tu hardware, según el diagnóstico"/>
            <Button x:Name="BtnSelSeguro" Content="Seguro" ToolTip="Nada que nadie vaya a echar de menos; incluye las reparaciones"/>
            <Button x:Name="BtnSelRendimiento" Content="Rendimiento" ToolTip="Lo seguro, y lo que cuesta batería, estética o funciones que no todo el mundo usa"/>
            <Button x:Name="BtnSelExtremo" Content="Extremo" ToolTip="Todo, también lo que cuesta seguridad o funciones importantes: cada uno se confirma por separado"/>
            <Button x:Name="BtnSelNinguno" Content="Ninguno"/>
          </WrapPanel>
          <WrapPanel Grid.Row="1" Grid.ColumnSpan="2" Margin="0,2,0,6">
            <TextBlock Text="Buscar:" VerticalAlignment="Center" Margin="0,0,6,0" Foreground="#9A9AA5"/>
            <TextBox x:Name="TweakSearch" Style="{StaticResource Field}" Width="200" AutomationProperties.Name="Buscar un ajuste" ToolTip="Por nombre, por lo que hace, o por su identificador (el de -Aplicar)"/>
            <TextBlock Text="Nivel:" VerticalAlignment="Center" Margin="10,0,6,0" Foreground="#9A9AA5"/>
            <ComboBox x:Name="TweakLevel" Width="130" AutomationProperties.Name="Nivel" SelectedIndex="0">
              <ComboBoxItem Content="Todos" Tag=""/>
              <ComboBoxItem Content="Seguro" Tag="1"/>
              <ComboBoxItem Content="Rendimiento" Tag="2"/>
              <ComboBoxItem Content="Extremo" Tag="3"/>
            </ComboBox>
            <TextBlock Text="Mostrar:" VerticalAlignment="Center" Margin="10,0,6,0" Foreground="#9A9AA5"/>
            <!-- What is left to do first: nobody comes here to read what is already fine. Set-JuicerGuiTweakFilter
                 adds how many there are of each. -->
            <ComboBox x:Name="TweakShow" Width="260" AutomationProperties.Name="Mostrar" SelectedIndex="0">
              <ComboBoxItem Content="Sin aplicar" Tag="Pendiente"/>
              <ComboBoxItem Content="Todos" Tag=""/>
              <ComboBoxItem Content="Aplicados" Tag="Aplicado"/>
              <ComboBoxItem Content="Recomendados para este equipo" Tag="Recomendado"/>
              <ComboBoxItem Content="Sólo los seleccionados" Tag="Marcado"/>
            </ComboBox>
          </WrapPanel>
          <ScrollViewer Grid.Row="2" Grid.Column="0" VerticalScrollBarVisibility="Auto">
            <StackPanel Margin="0,0,14,0">
              <TextBlock x:Name="TweakNone" Style="{StaticResource Note}" FontSize="14" Margin="0,14,0,4" Visibility="Collapsed"/>
              <StackPanel x:Name="TweakList"/>
            </StackPanel>
          </ScrollViewer>
          <!-- What to do with the selection, always in sight under the list. -->
          <DockPanel Grid.Row="3" Grid.ColumnSpan="2" Margin="0,8,0,0">
            <StackPanel Orientation="Horizontal" DockPanel.Dock="Right" Margin="0,0,-6,0">
              <CheckBox x:Name="ChkRestorePoint" Content="Punto de restauración antes" IsChecked="True" VerticalAlignment="Center" Margin="10,0,14,0" ToolTip="Antes de aplicar, un punto de restauración de Windows: la red de seguridad por si algo saliera mal"/>
              <Button x:Name="BtnSimulate" Content="Simular" ToolTip="Dice qué cambiaría cada ajuste seleccionado, sin cambiar nada"/>
              <Button x:Name="BtnUndoSelected" Content="Deshacer seleccionados"/>
              <Button x:Name="BtnApply" Content="Aplicar seleccionados" Style="{StaticResource Accent}" FontSize="14"/>
            </StackPanel>
            <TextBlock x:Name="TweakCount" Foreground="#F5B400" VerticalAlignment="Center" Margin="0,0,8,0" TextTrimming="CharacterEllipsis"/>
          </DockPanel>
          <Border Grid.Row="2" Grid.Column="1" Background="#1F1F25" CornerRadius="6" Padding="10,6,10,10">
            <TabControl x:Name="SideTabs" Background="Transparent" BorderThickness="0" Padding="0">
              <TabItem Header="Detalles" x:Name="TabSideDetail">
                <ScrollViewer VerticalScrollBarVisibility="Auto">
                  <StackPanel Margin="0,8,4,4">
                    <TextBlock x:Name="DetailPin" Foreground="#9A9AA5" FontSize="12" TextWrapping="Wrap" Margin="0,0,0,6" Visibility="Collapsed" Text="Fijo aquí: pulsa otro ajuste para cambiarlo."/>
                    <StackPanel x:Name="TweakDetail">
                      <TextBlock Style="{StaticResource Note}" Text="Pasa el ratón por un ajuste, o llega a él con el teclado: aquí verás qué hace, qué ganas, qué cuesta, si conviene a tu equipo y qué cambia exactamente. Al pulsarlo se queda fijo aquí hasta que pulses otro. ★ recomendado aquí · ✓ aplicado · – no aplica en este equipo. Todo se puede deshacer."/>
                    </StackPanel>
                  </StackPanel>
                </ScrollViewer>
              </TabItem>
              <TabItem Header="Preferencias" x:Name="TabSidePrefs">
                <ScrollViewer VerticalScrollBarVisibility="Auto">
                  <StackPanel>
                    <TextBlock Style="{StaticResource Note}" Margin="0,8,0,6" Text="Se aplican al encender o apagar."/>
                    <StackPanel x:Name="PrefPanel"/>
                    <TextBlock Text="Plan de energía" Style="{StaticResource Head}"/>
                    <TextBlock x:Name="PlanNote" Style="{StaticResource Note}"/>
                    <WrapPanel>
                      <Button x:Name="BtnPlanAdd" Content="Añadir y activar"/>
                      <Button x:Name="BtnPlanRemove" Content="Quitar"/>
                    </WrapPanel>
                    <TextBlock Text="DNS" Style="{StaticResource Head}"/>
                    <TextBlock x:Name="DnsNote" Style="{StaticResource Note}"/>
                    <ComboBox x:Name="DnsCombo" AutomationProperties.Name="Servidor DNS"/>
                    <WrapPanel>
                      <Button x:Name="BtnDns" Content="Usar este DNS"/>
                      <Button x:Name="BtnDnsUndo" Content="Volver al que tenía"/>
                    </WrapPanel>
                  </StackPanel>
                </ScrollViewer>
              </TabItem>
              <TabItem Header="Perfiles" x:Name="TabSideProfiles">
                <ScrollViewer VerticalScrollBarVisibility="Auto">
                  <StackPanel Margin="0,0,4,4">
                    <TextBlock Text="Tu selección" Style="{StaticResource Head}"/>
                    <TextBlock Style="{StaticResource Note}" Text="Lo que tienes marcado, como perfil propio: cárgalo más tarde o en otro PC para revisarlo y aplicarlo. Cargar sólo marca; no aplica nada."/>
                    <WrapPanel>
                      <Button x:Name="BtnSelSave" Content="Guardar selección…" ToolTip="Tu selección, como perfil propio: cárgalo más tarde o en otro PC para revisarla y aplicarla"/>
                      <Button x:Name="BtnSelLoad" Content="Cargar selección…" ToolTip="Marca los ajustes de un perfil guardado, sin aplicar nada todavía"/>
                    </WrapPanel>
                    <TextBlock Text="Lo aplicado en este PC" Style="{StaticResource Head}"/>
                    <TextBlock Style="{StaticResource Note}" Text="Exporta lo que Win Juicer ha aplicado aquí para hacer lo mismo en otro PC. Importar enseña lo que va a aplicar y lo aplica si dices que sí; se deshace como todo lo demás."/>
                    <WrapPanel>
                      <Button x:Name="BtnExport" Content="Exportar lo aplicado…" ToolTip="Lo que Win Juicer ha aplicado en este PC, para hacer lo mismo en otro"/>
                      <Button x:Name="BtnImport" Content="Importar…" ToolTip="Aplica una configuración exportada o una selección guardada"/>
                    </WrapPanel>
                  </StackPanel>
                </ScrollViewer>
              </TabItem>
            </TabControl>
          </Border>
        </Grid>
      </TabItem>

      <TabItem Header="Arranque" x:Name="TabInicio">
        <Grid Margin="14,10,14,10">
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
          <WrapPanel Grid.Row="0">
            <Button x:Name="BtnStartupJunk" Content="Desactivar los prescindibles" Style="{StaticResource Accent}"/>
            <Button x:Name="BtnStartupRefresh" Content="Volver a leer"/>
            <Button x:Name="BtnStartupStore" Content="Apps de la Tienda, en Configuración…" Visibility="Collapsed" ToolTip="Abre Configuración, Aplicaciones, Inicio: donde Windows deja encenderlas y apagarlas. Después, pulsa «Volver a leer»."/>
          </WrapPanel>
          <TextBlock Grid.Row="1" Style="{StaticResource Note}" Text="Lo que arranca solo al iniciar sesión. Apagar no borra nada: es el mismo interruptor del Administrador de tareas; las tareas programadas se desactivan y los servicios pasan a manual. Prescindible: funciona igual abriéndolo cuando lo necesites. Las apps de la Tienda sólo se cambian desde la Configuración de Windows."/>
          <ScrollViewer Grid.Row="2" VerticalScrollBarVisibility="Auto">
            <Grid>
              <Grid.ColumnDefinitions><ColumnDefinition Width="*" MaxWidth="1180"/></Grid.ColumnDefinitions>
              <StackPanel x:Name="StartupPanel" Margin="0,4,8,0"/>
            </Grid>
          </ScrollViewer>
        </Grid>
      </TabItem>

      <TabItem Header="Debloat" x:Name="TabDebloat">
        <Grid Margin="14,10,14,10">
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
          <WrapPanel Grid.Row="0">
            <Button x:Name="BtnDebloatRecommended" Content="Seleccionar las seguras" Style="{StaticResource Accent}"/>
            <Button x:Name="BtnDebloatNone" Content="Ninguna"/>
            <Button x:Name="BtnDebloatRemove" Content="Quitar seleccionadas"/>
            <Button x:Name="BtnDebloatRefresh" Content="Volver a leer"/>
            <Button x:Name="BtnDebloatReinstall" Content="Reinstalar quitadas…"/>
          </WrapPanel>
          <TextBlock Grid.Row="1" Style="{StaticResource Note}" Text="Sólo aparecen las apps que están instaladas. Quitar una la desinstala para todos los usuarios y borra lo que guarda dentro; deshacer la reinstala vacía desde Microsoft Store, sólo en tu cuenta. Una app cerrada no cuesta FPS: esto es espacio, actualizaciones en segundo plano y un menú Inicio limpio. «Necesaria aquí» marca lo que tu equipo usa."/>
          <ScrollViewer Grid.Row="2" VerticalScrollBarVisibility="Auto">
            <StackPanel x:Name="DebloatPanel" Margin="0,0,8,0"/>
          </ScrollViewer>
        </Grid>
      </TabItem>

      <TabItem Header="Instalar" x:Name="TabInstalar">
        <Grid Margin="14,10,14,10">
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
          <WrapPanel Grid.Row="0">
            <TextBlock Text="Buscar:" VerticalAlignment="Center" Margin="0,0,6,0" Foreground="#9A9AA5"/>
            <TextBox x:Name="SearchBox" Style="{StaticResource Field}" Width="220" AutomationProperties.Name="Buscar un programa" ToolTip="Por nombre o por lo que hace (Ctrl+F)"/>
            <Button x:Name="BtnInstallSuggested" Content="Sugeridos para este equipo"/>
            <Button x:Name="BtnInstallNone" Content="Ninguno"/>
            <Button x:Name="BtnUpgradeAll" Content="Actualizar todo" Margin="12,3,6,3" ToolTip="Actualiza lo que winget reconoce y puede comparar"/>
            <Button x:Name="BtnInstalledRefresh" Content="Ver lo instalado"/>
          </WrapPanel>
          <TextBlock x:Name="InstallNote" Grid.Row="1" Style="{StaticResource Note}" Text="Con winget, en su propia ventana para que veas el progreso. ✓ ya instalado · ★ sugerido para este equipo."/>
          <ScrollViewer Grid.Row="2" VerticalScrollBarVisibility="Auto">
            <StackPanel>
              <TextBlock x:Name="AppSearchNone" Style="{StaticResource Note}" FontSize="14" Margin="0,14,0,4" Visibility="Collapsed"/>
              <WrapPanel x:Name="AppsPanel" Margin="0,0,8,0"/>
            </StackPanel>
          </ScrollViewer>
          <DockPanel Grid.Row="3" Margin="0,8,0,0" LastChildFill="False">
            <StackPanel Orientation="Horizontal" DockPanel.Dock="Right" Margin="0,0,-6,0">
              <Button x:Name="BtnUninstall" Content="Desinstalar seleccionados"/>
              <Button x:Name="BtnInstall" Content="Instalar seleccionados" Style="{StaticResource Accent}" FontSize="14"/>
            </StackPanel>
          </DockPanel>
        </Grid>
      </TabItem>

      <TabItem Header="Mantenimiento" x:Name="TabMantenimiento">
        <ScrollViewer VerticalScrollBarVisibility="Auto">
          <StackPanel Margin="14,4,14,10">
            <TextBlock Text="Limpieza y reparación" Style="{StaticResource Head}"/>
            <TextBlock Style="{StaticResource Note}" Text="Cada tarea se abre en su propia ventana y no se puede deshacer. Restablecer la red borra la IP y el DNS puestos a mano; antes guarda una copia. La caché de shaders y Prefetch no se tocan: vaciarlas hace que la próxima partida tenga tirones."/>
            <!-- By what somebody comes here for. -->
            <Grid>
              <Grid.ColumnDefinitions><ColumnDefinition Width="110"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
              <TextBlock Grid.Row="0" Text="Limpiar" Foreground="#9A9AA5" Margin="0,10,0,0"/>
              <WrapPanel Grid.Row="0" Grid.Column="1">
                <Button x:Name="BtnCleanup" Content="Limpiar temporales" ToolTip="Archivos temporales, informes de errores y descargas de Windows Update. Antes te enseña cuánto se liberaría y pregunta."/>
                <Button x:Name="BtnComponents" Content="Limpiar componentes (WinSxS)" ToolTip="Quita las versiones antiguas de piezas de Windows que quedan guardadas tras cada actualización. Puede tardar varios minutos."/>
                <Button x:Name="BtnOptimize" Content="Optimizar unidades (TRIM)" ToolTip="El mantenimiento de los discos: segundos en un SSD, y en un disco duro lo desfragmenta, que puede tardar horas. Si tienes alguno, avisa antes."/>
              </WrapPanel>
              <TextBlock Grid.Row="1" Text="Reparar" Foreground="#9A9AA5" Margin="0,10,0,0"/>
              <WrapPanel Grid.Row="1" Grid.Column="1">
                <Button x:Name="BtnRepair" Content="Reparar Windows (DISM + SFC)" ToolTip="Busca archivos de Windows dañados y los repara con las herramientas de Microsoft. Puede tardar un buen rato."/>
                <Button x:Name="BtnNetReset" Content="Restablecer la red" ToolTip="Para cuando dice «conectado» y no hay internet. Antes te dice qué perderías de lo que tengas puesto a mano, y pregunta."/>
                <Button x:Name="BtnWuReset" Content="Restablecer Windows Update" ToolTip="Para cuando las actualizaciones se atascan o fallan siempre igual. Pregunta antes."/>
              </WrapPanel>
              <TextBlock Grid.Row="2" Text="Por si acaso" Foreground="#9A9AA5" Margin="0,10,0,0"/>
              <WrapPanel Grid.Row="2" Grid.Column="1">
                <Button x:Name="BtnRestorePoint" Content="Crear punto de restauración" ToolTip="Una copia de cómo están ahora los archivos del sistema, los drivers y el registro, para volver a ella desde Windows si algo va mal"/>
                <Button x:Name="BtnOpenLog" Content="Abrir el registro de Win Juicer" ToolTip="El archivo registro.log: lo que Win Juicer ha hecho y lo que ha fallado, con su fecha. Se abre con el Bloc de notas."/>
              </WrapPanel>
            </Grid>
            <TextBlock Text="Componentes de Windows" Style="{StaticResource Head}"/>
            <TextBlock Style="{StaticResource Note}" Text="Se activan o desactivan al momento; algunos preguntan antes o piden reiniciar."/>
            <StackPanel x:Name="CompPanel"/>
          </StackPanel>
        </ScrollViewer>
      </TabItem>

      <TabItem Header="Ajuste fino" x:Name="TabAjusteFino">
        <ScrollViewer VerticalScrollBarVisibility="Auto">
          <StackPanel Margin="14,4,14,10">
            <TextBlock Text="Undervolt y overclock para tu equipo" Style="{StaticResource Head}"/>
            <TextBlock Style="{StaticResource Note}" Text="El del procesador va en la BIOS: la placa lo guarda y lo aplica en cada arranque sin ningún programa, y Win Juicer no instala drivers de núcleo para tocarlo desde Windows (Defender los marca como vulnerables y los anti-trampas los vigilan). El de la gráfica, en su herramienta (Afterburner, AMD Software o Intel), que lo aplica al iniciar si se lo pides. Aquí tienes los valores de partida para tus componentes."/>
            <StackPanel x:Name="FineGuidePanel"/>
            <TextBlock Text="Lo que has aplicado" Style="{StaticResource Head}"/>
            <TextBlock Style="{StaticResource Note}" Text="Apúntalo y Win Juicer lo recordará: en cada inicio de sesión comprueba que una actualización de BIOS no lo ha borrado, que la RAM sigue a su velocidad y que no hay errores ni cuelgues desde entonces, y te avisa si algo cambia."/>
            <Grid Margin="0,4,0,0">
              <Grid.ColumnDefinitions><ColumnDefinition Width="160"/><ColumnDefinition Width="*" MaxWidth="560"/></Grid.ColumnDefinitions>
              <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
              <TextBlock Grid.Row="0" Text="Procesador (BIOS)" VerticalAlignment="Center" Foreground="#9A9AA5"/>
              <TextBox Grid.Row="0" Grid.Column="1" x:Name="FineCpu" Style="{StaticResource Field}" AutomationProperties.Name="Ajuste del procesador" ToolTip="Por ejemplo: Curve Optimizer -30, o offset -40 mV"/>
              <TextBlock Grid.Row="1" Text="Gráfica" VerticalAlignment="Center" Foreground="#9A9AA5"/>
              <TextBox Grid.Row="1" Grid.Column="1" x:Name="FineGpu" Style="{StaticResource Field}" AutomationProperties.Name="Ajuste de la gráfica" ToolTip="Por ejemplo: curva 900 mV a 1900 MHz, memoria +500"/>
              <TextBlock Grid.Row="2" Text="Programa que la aplica" VerticalAlignment="Center" Foreground="#9A9AA5"/>
              <ComboBox Grid.Row="2" Grid.Column="1" x:Name="FineGpuTool" AutomationProperties.Name="Programa que aplica el ajuste de la gráfica" Width="220" HorizontalAlignment="Left" SelectedIndex="0">
                <ComboBoxItem Content="Nada / no lo sé" Tag=""/>
                <ComboBoxItem Content="MSI Afterburner" Tag="Afterburner"/>
                <ComboBoxItem Content="AMD Software (Adrenalin)" Tag="Adrenalin"/>
                <ComboBoxItem Content="Intel Graphics Software" Tag="Intel"/>
              </ComboBox>
            </Grid>
            <CheckBox x:Name="FineWatch" Content="Comprobarlo cada vez que inicio sesión y avisarme" IsChecked="True"/>
            <WrapPanel>
              <Button x:Name="BtnFineSave" Content="Apuntar mi ajuste" Style="{StaticResource Accent}"/>
              <Button x:Name="BtnFineForget" Content="Olvidarlo"/>
            </WrapPanel>
            <StackPanel x:Name="FineCheckPanel"/>
          </StackPanel>
        </ScrollViewer>
      </TabItem>

      <TabItem Header="No hacemos" x:Name="TabMitos">
        <ScrollViewer VerticalScrollBarVisibility="Auto">
          <Grid>
            <Grid.ColumnDefinitions><ColumnDefinition Width="*" MaxWidth="928"/></Grid.ColumnDefinitions>
            <StackPanel x:Name="MythsPanel" Margin="14,4,14,10"/>
          </Grid>
        </ScrollViewer>
      </TabItem>
    </TabControl>

    <Border Grid.Row="3" Background="#141417" Padding="12,6">
      <DockPanel>
        <ProgressBar x:Name="Busy" Width="140" Height="4" IsIndeterminate="True" Visibility="Collapsed" DockPanel.Dock="Right" Margin="12,0,0,0" Foreground="#F5B400" Background="#33333C" BorderThickness="0"/>
        <!-- Not Btn…: those go off while something runs, and this one is for then. As tall as the line of text. -->
        <Button x:Name="CancelTask" Content="Cancelar" DockPanel.Dock="Right" Visibility="Collapsed" Padding="10,1" FontSize="12" Margin="12,-2,0,-2" ToolTip="Para lo que está en marcha. Sólo aparece cuando pararlo no deja nada a medias."/>
        <Button x:Name="BtnReboot" Content="Reiniciar…" DockPanel.Dock="Right" Visibility="Collapsed" Padding="10,1" FontSize="12" Margin="12,-2,0,-2" ToolTip="Pregunta antes de reiniciar"/>
        <TextBlock x:Name="RebootNote" Foreground="#F5B400" DockPanel.Dock="Right" Margin="12,0,0,0" TextTrimming="CharacterEllipsis" MaxWidth="520"/>
        <!-- For all the preferences clicked so far: once, when the person wants. -->
        <Button x:Name="BtnExplorer" Content="Reiniciar el Explorador" DockPanel.Dock="Right" Visibility="Collapsed" Padding="10,1" FontSize="12" Margin="12,-2,0,-2" ToolTip="Para ver esos cambios. Cierra las ventanas de carpetas que tengas abiertas, y la barra de tareas desaparece un momento."/>
        <TextBlock x:Name="Status" Foreground="#9A9AA5" TextTrimming="CharacterEllipsis" Text="Listo." ToolTipService.ShowDuration="60000"/>
      </DockPanel>
    </Border>
  </Grid>
</Window>
'@

function Get-JuicerGuiNames {
    param([string]$Xaml = $script:GuiXaml)
    $doc = [xml]$Xaml
    # Names inside control templates belong to each template, not the window.
    @($doc.SelectNodes("//*[@*[local-name()='Name']][not(ancestor::*[local-name()='ControlTemplate'])]") | ForEach-Object { $_.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml') } | Where-Object { $_ })
}

# --- Small builders ------------------------------------------------------------------

function New-JuicerUi {
    param([string]$Type, [hashtable]$Props = @{})
    $o = New-Object "System.Windows.Controls.$Type"
    foreach ($k in $Props.Keys) { $o.$k = $Props[$k] }
    $o
}

function Set-JuicerGridColumn {
    param($Element, [int]$Column)
    ('System.Windows.Controls.Grid' -as [type])::SetColumn($Element, $Column)
}

function New-JuicerTip {
    param([string[]]$Lines)
    New-JuicerUi TextBlock @{ Text = (@($Lines | Where-Object { $_ }) -join "`n`n"); TextWrapping = 'Wrap'; MaxWidth = 480 }
}

# What a screen reader says of something whose content is not plain text: a row, a tile, a card.
function Set-JuicerUiName {
    param($Element, [string]$Text)
    ('System.Windows.Automation.AutomationProperties' -as [type])::SetName($Element, $Text)
}

# A row of a list, in columns that line up with those of the other rows: fixed widths, and «*» for the
# one that takes what is left. What goes in it is placed with Set-JuicerGridColumn.
function New-JuicerGuiRow {
    param([string[]]$Widths)
    $grid = New-JuicerUi Grid
    foreach ($w in $Widths) {
        $column = New-Object System.Windows.Controls.ColumnDefinition
        $column.Width = $w
        [void]$grid.ColumnDefinitions.Add($column)
    }
    $grid
}

# --- Questions and notices -----------------------------------------------------------
#
# A window of their own instead of Windows' white box. A long list scrolls instead of running off the
# screen, the buttons are always in sight, and each one says what it does instead of «Sí» or «No».
# No Btn… names: none of these belong to the main window.

$script:GuiDialogXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Win Juicer" Width="560" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False"
        Background="#1F1F25" Foreground="#E8E8E8" FontFamily="Segoe UI" FontSize="13">
  <DockPanel x:Name="DialogRoot">
    <Border DockPanel.Dock="Bottom" Background="#1B1B1F" Padding="20,9">
      <StackPanel x:Name="DialogButtons" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,0,-6,0">
        <Button x:Name="DialogYes" MinWidth="96"/>
        <Button x:Name="DialogNo" MinWidth="96"/>
      </StackPanel>
    </Border>
    <TextBlock x:Name="DialogAsk" DockPanel.Dock="Bottom" FontWeight="SemiBold" TextWrapping="Wrap" Margin="62,0,20,18"/>
    <Border x:Name="DialogBadge" DockPanel.Dock="Left" Width="28" Height="28" CornerRadius="14" VerticalAlignment="Top" Margin="20,18,14,18">
      <TextBlock x:Name="DialogMark" FontSize="17" FontWeight="Bold" Foreground="#1B1B1F" HorizontalAlignment="Center" VerticalAlignment="Center"/>
    </Border>
    <TextBlock x:Name="DialogTitle" DockPanel.Dock="Top" FontSize="16" FontWeight="SemiBold" TextWrapping="Wrap" Margin="0,21,20,10"/>
    <!-- A text box that nobody can write in: it scrolls, also with the keyboard, and can be copied. -->
    <TextBox x:Name="DialogBody" IsReadOnly="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" VerticalContentAlignment="Top"
             Background="Transparent" BorderThickness="0" Foreground="#C8C8D0" Padding="0" Margin="-2,0,10,18" AutomationProperties.Name="Detalles"/>
  </DockPanel>
</Window>
'@

# The sign of each kind and its colour.
$script:GuiDialogMarks = @{ Information = @('i', '#4EA1FF'); Question = @('?', '#F5B400'); Warning = @('!', '#F5B400'); Error = @('×', '#FF8A80') }

# What goes where. Pure text. Title: the first paragraph if it is one short line, or the question it
# starts with. Ask: the question it ends with, always in sight above the buttons («¿Seguir?» alone is
# left out: the buttons already say what happens). Body: the rest, which is what scrolls.
# Text: all of it in order, for who cannot see the dialog (the tests, and Windows' box).
function Get-JuicerDialogParts {
    param([string]$Text, [string[]]$List = @())
    $opens = [char]0xBF
    $paras = @((([string]$Text) -replace "`r`n", "`n") -split '\n[ \t]*\n' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $ask = ''
    if ($paras.Count -gt 0) {
        $last = $paras[-1]
        $at = $last.LastIndexOf($opens)
        if ($at -ge 0 -and $last[$last.Length - 1] -eq [char]'?') {
            $ask = $last.Substring($at)
            $before = $last.Substring(0, $at).Trim()
            $paras = @($paras | Select-Object -First ($paras.Count - 1))
            if ($before) { $paras += $before }
        }
    }
    $items = @($List | Where-Object { $_ } | ForEach-Object { "· $_" })
    if ($items.Count -gt 0) { $paras += ($items -join "`n") }
    $all = $(if ($items.Count -gt 0) { (@($paras) + @($ask) | Where-Object { $_ }) -join "`n`n" } else { [string]$Text })
    if ($paras.Count -eq 0) { return @{ Title = $ask; Body = ''; Ask = ''; Text = $all } }
    if ($ask -eq "${opens}Seguir?") { $ask = '' }
    $title = ''
    $first = $paras[0]
    $rest = @($paras | Select-Object -Skip 1)
    $line = ($first -split "`n")[0]
    $mark = $first.IndexOf('? ', [StringComparison]::Ordinal)
    if ($first[0] -eq $opens -and $mark -gt 0) {
        $title = $first.Substring(0, $mark + 1)
        $rest = @($first.Substring($mark + 2)) + $rest
    } elseif ($line.Length -le 90 -and ($line.Length -eq $first.Length -or $line[$line.Length - 1] -eq [char]':')) {
        $title = $line -replace ':$'
        if ($line.Length -lt $first.Length) { $rest = @($first.Substring($line.Length + 1)) + $rest }
    } else {
        $rest = @($paras)
    }
    @{ Title = $title; Body = ($rest -join "`n`n"); Ask = $ask; Text = $all }
}

# Windows' box has no scroll bar: with more lines than fit on a laptop, its buttons end up off the screen.
function Limit-JuicerDialogText {
    param([string]$Text, [int]$Max = 28)
    $lines = @($Text -split "`n")
    if ($lines.Count -le $Max) { return $Text }
    (@($lines | Select-Object -First ($Max - 1)) + "… y $($lines.Count - $Max + 1) líneas más") -join "`n"
}

# The dialog, built and not shown: @{ Window; C (its controls); Yes; No }. MaxHeight: 0 is 80 % of the
# screen. It takes its styles from the main window, so without one there is no dialog.
function New-JuicerGuiDialog {
    param([hashtable]$Parts, [string]$Kind, [string]$Buttons, [string]$YesText, [string]$NoText, [string]$OkText, [double]$MaxHeight = 0)
    if (-not $script:Gui -or -not $script:Gui.Window) { throw 'No hay ventana principal.' }
    $win = ('System.Windows.Markup.XamlReader' -as [type])::Load((New-Object System.Xml.XmlNodeReader ([xml]$script:GuiDialogXaml)))
    $win.Resources = $script:Gui.Window.Resources
    $win.Icon = $script:Gui.Window.Icon
    $d = @{}
    foreach ($n in (Get-JuicerGuiNames $script:GuiDialogXaml)) { $d[$n] = $win.FindName($n) }
    if ($MaxHeight -le 0) { $MaxHeight = 0.8 * ('System.Windows.SystemParameters' -as [type])::WorkArea.Height }
    # Of the content: the height of the window follows it.
    $d.DialogRoot.MaxHeight = [Math]::Max(260, $MaxHeight - 40)
    $sign = $script:GuiDialogMarks[$Kind]
    if (-not $sign) { $sign = $script:GuiDialogMarks.Information }
    $d.DialogMark.Text = $sign[0]
    $d.DialogBadge.Background = $sign[1]
    foreach ($pair in @(@('DialogTitle', $Parts.Title), @('DialogBody', $Parts.Body), @('DialogAsk', $Parts.Ask))) {
        $d[$pair[0]].Text = $pair[1]
        $d[$pair[0]].Visibility = $(if ($pair[1]) { 'Visible' } else { 'Collapsed' })
    }
    # Without a title the text starts level with the sign.
    if (-not $Parts.Title) { $d.DialogBody.Margin = '-2,23,10,18' }
    $asks = $Buttons -eq 'YesNo'
    $d.DialogYes.Content = $YesText
    $d.DialogYes.Visibility = $(if ($asks) { 'Visible' } else { 'Collapsed' })
    $d.DialogNo.Content = $(if ($asks) { $NoText } else { $OkText })
    # Enter does what is asked for, except in a warning: there, it does nothing. Esc never does it.
    $main = $(if ($asks -and $Kind -ne 'Warning') { $d.DialogYes } else { $d.DialogNo })
    $main.IsDefault = $true
    $main.Style = $win.FindResource('Accent')
    $d.DialogNo.IsCancel = $true
    ('System.Windows.Input.FocusManager' -as [type])::SetFocusedElement($win, $main)
    $d.DialogYes.Add_Click({ ('System.Windows.Window' -as [type])::GetWindow($this).DialogResult = $true })
    @{ Window = $win; C = $d }
}

# A message, or a question with two buttons. Returns 'Yes', 'No' or 'OK'; closing it without answering
# is 'No' (or 'OK').
#   Text     paragraphs separated by an empty line; see Get-JuicerDialogParts for where each one goes.
#   Kind     Information, Question, Error, or Warning: what cannot be undone or costs something. In a
#            Warning, the button that Enter presses is the one that does nothing.
#   Buttons  OK (one, «Entendido») or YesNo (two).
#   YesText  what the first button does, with a verb: «Aplicar», «Quitar»… NoText, the other one.
#   List     lines shown after the text and before its last question, each with its «·».
#   NoOwner  there is no window to put it over (it did not open, or it has closed).
# Silent: the tests drive the window with nobody to click, so messages are collected and every
# question is answered «No».
function Show-JuicerGuiMessage {
    param([string]$Text, [string]$Kind = 'Information', [string]$Buttons = 'OK', [string]$YesText = 'Seguir', [string]$NoText = 'Cancelar', [string]$OkText = 'Entendido', [string[]]$List = @(), [switch]$NoOwner)
    $parts = Get-JuicerDialogParts $Text $List
    if ($script:Gui -and $null -ne $script:Gui.Silent) { [void]$script:Gui.Silent.Add("[$Kind] $($parts.Text)"); return 'No' }
    try {
        $dialog = New-JuicerGuiDialog $parts $Kind $Buttons $YesText $NoText $OkText
        $win = $dialog.Window
        Set-JuicerWindowDark $win
        $owner = $script:Gui.Window
        if (-not $NoOwner -and $owner.IsVisible) {
            $win.Owner = $owner
            $win.WindowStartupLocation = 'CenterOwner'
        } else {
            $win.WindowStartupLocation = 'CenterScreen'
            $win.ShowInTaskbar = $true
        }
        $yes = [bool]$win.ShowDialog()
        if ($Buttons -ne 'YesNo') { return 'OK' }
        return $(if ($yes) { 'Yes' } else { 'No' })
    } catch {
        Write-JuicerLog "No se pudo abrir el aviso y se usa el de Windows: $_"
    }
    # Its buttons cannot be named: what each one does is said in the text.
    $plain = Limit-JuicerDialogText $parts.Text
    if ($Buttons -eq 'YesNo') { $plain += "`n`n(Sí: $YesText. No: $NoText.)" }
    $mb = 'System.Windows.MessageBox' -as [type]
    if ($NoOwner -or -not $script:Gui -or -not $script:Gui.Window -or -not $script:Gui.Window.IsVisible) { return [string]$mb::Show($plain, 'Win Juicer', $Buttons, $Kind) }
    [string]$mb::Show($script:Gui.Window, $plain, 'Win Juicer', $Buttons, $Kind)
}

# Whether the person says yes. YesText is the verb of what will be done.
function Confirm-JuicerGui {
    param([string]$Text, [string]$Kind = 'Question', [string]$YesText = 'Seguir', [string]$NoText = 'Cancelar', [string[]]$List = @())
    (Show-JuicerGuiMessage $Text $Kind 'YesNo' -YesText $YesText -NoText $NoText -List $List) -eq 'Yes'
}

# The buttons that only move around, tick boxes or show something that is already there: never off
# because something is running. None of them may start a task (tests/Ventana.Tests.ps1 looks).
$script:GuiAlwaysOn = @(
    'BtnGameBack', 'BtnGameIntroClose', 'BtnGameWhy', 'BtnPacerOptions', 'BtnGamesShowHidden', 'BtnHomeGames', 'BtnHomeAudit'
    'BtnHomeResultAll', 'BtnHomeResultClose', 'BtnNewsAll', 'BtnNewsClose', 'BtnUpdateCopy', 'BtnAuditSave', 'BtnOpenLog', 'BtnDebloatRecommended', 'BtnDebloatNone', 'BtnDebloatReinstall', 'BtnInstallSuggested', 'BtnInstallNone'
    'BtnSelRecomendado', 'BtnSelSeguro', 'BtnSelRendimiento', 'BtnSelExtremo', 'BtnSelNinguno', 'BtnSelSave', 'BtnSelLoad', 'BtnStartupStore'
)

# A button off because of what the window shows (nothing to recalculate,
# nothing calibrated): the end of a task must not turn it back on. Why: what its tooltip says then,
# because a grey button alone explains nothing.
function Set-JuicerGuiButton {
    param([string]$Name, [bool]$Enabled, [string]$Why = '')
    if ($Enabled) { $script:Gui.Off.Remove($Name) } else { $script:Gui.Off[$Name] = $true }
    $b = $script:Gui.C[$Name]
    $b.IsEnabled = $Enabled -and (-not $script:Gui.Busy -or $script:GuiAlwaysOn -contains $Name)
    if (-not $Why) { return }
    if (-not $script:Gui.Tips.ContainsKey($Name)) {
        $script:Gui.Tips[$Name] = $b.ToolTip
        ('System.Windows.Controls.ToolTipService' -as [type])::SetShowOnDisabled($b, $true)
    }
    $b.ToolTip = $(if ($Enabled) { $script:Gui.Tips[$Name] } else { $Why })
}

# The bar is one line and cuts what does not fit: whole, in its tooltip.
function Set-JuicerGuiStatus {
    param([string]$Text)
    $status = $script:Gui.C.Status
    $new = [string]$status.Text -cne $Text
    $status.Text = $Text
    $status.ToolTip = $(if ($Text) { $Text } else { $null })
    if (-not $new -or -not $script:Gui.Spoken) { return }
    # Read aloud when there is a screen reader; without one, there is no peer and nothing to do.
    try {
        $peer = ('System.Windows.Automation.Peers.UIElementAutomationPeer' -as [type])::FromElement($status)
        if ($peer) { $peer.RaiseAutomationEvent('LiveRegionChanged') }
    } catch {
        $script:Gui.Spoken = $false
    }
}

# Busy is work the person asked for: meanwhile the buttons that would start more are off. Readings
# (Quiet) leave them all on, and what is clicked waits its turn.
function Set-JuicerGuiBusy {
    param([bool]$Busy, [string]$Text = '')
    $script:Gui.Busy = $Busy
    foreach ($name in $script:Gui.C.Keys) {
        if ($name -like 'Btn*') { $script:Gui.C[$name].IsEnabled = (-not $Busy -or $script:GuiAlwaysOn -contains $name) -and -not $script:Gui.Off.ContainsKey($name) }
    }
    # The preferences stay on: what is clicked meanwhile is added to what is waiting (Add-JuicerGuiToggle).
    foreach ($p in 'CompPanel', 'StartupPanel') { $script:Gui.C[$p].IsEnabled = -not $Busy }
    if ($Text) { Set-JuicerGuiStatus $Text }
}

# A bar with what is done out of what there is to do, when the work says it (Step and Steps), and one
# that just moves when it does not. One more at the end: after the last change its state is still read.
function Set-JuicerGuiBar {
    param($Bar, [int]$Step, [int]$Steps)
    $Bar.IsIndeterminate = $Steps -le 0
    if ($Steps -le 0) { return }
    $Bar.Maximum = $Steps + 1
    $Bar.Value = $Step
}

# The bar, whenever something is running, and «Cancelar» only when stopping it leaves nothing halfway.
function Show-JuicerGuiProgress {
    $c = $script:Gui.C
    $t = $script:Gui.Task
    $sync = $script:Gui.Sync
    $c.Busy.Visibility = $(if ($t) { 'Visible' } else { 'Collapsed' })
    Set-JuicerGuiBar $c.Busy ([int]$sync.Step) $(if ($t) { [int]$sync.Steps } else { 0 })
    $can = $t -and -not $t.Cancelled -and $script:CancellableWork -contains $t.Work -and -not $sync.Mutating
    $c.CancelTask.Visibility = $(if ($can) { 'Visible' } else { 'Collapsed' })
    # «Optimizar ahora» shows it in its card too, where it was asked for.
    $mine = [bool]($t -and [string]$t.Key -eq 'optimizar')
    $c.HomeRun.Visibility = $(if ($mine) { 'Visible' } else { 'Collapsed' })
    $c.HomeOptimizeNote.Visibility = $(if ($mine) { 'Collapsed' } else { 'Visible' })
    if (-not $mine) { return }
    $c.HomeRunText.Text = $(if ($sync.Status) { [string]$sync.Status } else { [string]$t.Status })
    Set-JuicerGuiBar $c.HomeRunBar ([int]$sync.Step) ([int]$sync.Steps)
}

# --- Background work -----------------------------------------------------------------
#
# Each piece of work runs as a scriptblock inside the module, in a runspace
# of its own. The runner gives it $Sync, whose Status is shown live in the
# status bar, and $A, the arguments. It returns one hashtable.

$script:GuiWork = @{
    # Each part on its own: hardware that cannot be read, or no internet for
    # the version check, must not leave the window waiting for ever.
    Init       = {
        $Sync.Status = 'Leyendo el hardware…'
        $hw = $null
        try { $hw = Get-JuicerHardwareProfile } catch { Write-JuicerLog "No se pudo leer el hardware: $_" }
        $hwOk = [bool]$hw
        if (-not $hw) { $hw = @{ Cpu = @{}; Gpus = @(); Modules = @() } }
        $advice = @{}
        try { $advice = Get-JuicerAdvice $hw } catch { Write-JuicerLog "Sin consejos para este equipo: $_" }
        # A corrupt journal is told to the person (and a backup offered) once the window is up. One that is
        # only busy (another program has it open) is not corrupt: that is said, and nothing offered.
        $journalError = $null
        $journalKind = ''
        $journalBackup = $false
        try {
            [void](Read-JuicerJournal)
        } catch {
            $journalError = "$_"
            $journalKind = [string]$script:JournalReadKind
            $journalBackup = $journalKind -ne 'Ocupado' -and [bool](Test-JuicerJournalFile (Get-JuicerJournalBackupPath))
        }
        $Sync.Status = 'Comprobando el estado de cada ajuste…'
        # A snapshot that fails must not leave the window waiting for ever (Ready would never turn on):
        # an empty one draws every tweak as "unknown" and the next action refreshes it.
        $snapshot = $null
        # The details of each tweak are not needed to draw the lists: they come with the Ready task.
        try { $snapshot = Get-JuicerGuiSnapshot -SkipChanges } catch { Write-JuicerLog "No se pudo leer el estado de los ajustes: $_" }
        if (-not $snapshot) { $snapshot = @{ States = @{}; Dns = @(); Changes = @{}; Drift = @() } }
        @{ Hw = $hw; HwOk = $hwOk; Advice = $advice; Snapshot = $snapshot; JournalError = $journalError; JournalKind = $journalKind; JournalBackup = $journalBackup }
    }
    # The copy in Program Files, which is what the tasks run (the protection's among them), follows
    # this version. Before the window it held up opening; closing before it runs does it then.
    CopyUpdate = {
        $Sync.Status = 'Poniendo al día la copia de Program Files…'
        Enter-JuicerGuiChange $Sync
        try { Update-JuicerCopy; $Sync.CopyDone = $true } catch { Write-JuicerLog "No se pudo poner al día la copia de Program Files: $_" } finally { $Sync.Mutating = $false }
        @{ Done = [bool]$Sync.CopyDone }
    }
    # What does not hold up the first draw. The content protection first, put back if something
    # changed it: nothing that can take long, such as the internet, goes before it. Then the tasks of
    # an older version, the account check, and what waited for a game to close or an older recipe left
    # behind. Each part runs whatever happens to the others.
    Extras     = {
        $out = @{ User = $null; Shield = $null; GameFixes = @(); Pending = $null }
        $Sync.Status = 'Revisando la protección…'
        Enter-JuicerGuiChange $Sync
        try { [void](Repair-JuicerShield); $Sync.ShieldDone = $true; $out.Shield = Get-JuicerShieldInfo } catch { Write-JuicerLog "No se pudo revisar la protección: $_" } finally { $Sync.Mutating = $false }
        # Tasks of an older version that open a window at sign-in: swap their action.
        Enter-JuicerGuiChange $Sync
        try { Repair-JuicerTaskWindows } catch { Write-JuicerLog "No se pudieron revisar las tareas: $_" } finally { $Sync.Mutating = $false }
        # Who already had the fine tuning watched keeps the script of the day it was asked for until it is written again.
        Enter-JuicerGuiChange $Sync
        try { Update-JuicerTuneWatch } catch { Write-JuicerLog "No se pudo poner al día la vigilancia del ajuste fino: $_" } finally { $Sync.Mutating = $false }
        try { $out.User = Get-JuicerUserMismatch } catch { Write-JuicerLog "No se pudo comparar usuarios: $_" }
        $Sync.Status = 'Poniendo al día lo de tus juegos…'
        $games = @()
        Enter-JuicerGuiChange $Sync
        try { $games = @(Invoke-JuicerPacerPending) + @(Repair-JuicerGameSetups) } catch { Write-JuicerLog "No se pudo poner al día lo de los juegos: $_" } finally { $Sync.Mutating = $false }
        $out.GameFixes = @($games | ForEach-Object { @{ Title = $_.Title; Outcome = $_.Outcome; Message = $_.Message } })
        $out.Pending = Get-JuicerGuiPending
        $out
    }
    # On its own and the last one: it depends on the internet, and nothing waits for it.
    Update     = {
        $Sync.Status = 'Buscando versiones nuevas…'
        $new = $null
        try { $new = Get-JuicerUpdateNotice } catch { Write-JuicerLog "Sin comprobar versiones nuevas: $_" }
        @{ Update = $new }
    }
    # «Listo para jugar» on its own, to redraw it after a change (HAGS waits for a restart).
    # With Changes, it also reads what each tweak changes (the first time, after the window is up).
    Ready      = {
        $Sync.Status = 'Revisando si todo está listo para jugar…'
        $r = @{ Ready = @(Get-JuicerReady) }
        if ($A.Changes) { $r.Changes = Get-JuicerTweakChanges }
        $r
    }
    Frames     = {
        @{ Findings = @(Invoke-JuicerFrameCapture -Seconds ([int]$A.Seconds) -Delay 10 -OnStatus { param($t) $Sync.Status = $t }) }
    }
    FineTune   = {
        if ($A.Save) {
            $Sync.Status = 'Apuntando tu ajuste…'
            [void](Save-JuicerTuneRecord -Cpu $A.Cpu -Gpu $A.Gpu -GpuTool $A.Tool)
            if ($A.Watch) { Register-JuicerTuneWatch } else { Unregister-JuicerTuneWatch }
        }
        if ($A.Forget) { Remove-JuicerTuneRecord; Unregister-JuicerTuneWatch }
        $Sync.Status = 'Comprobando tu ajuste fino…'
        $gpus = @(Get-JuicerVideoControllers | ForEach-Object { Get-JuicerGpuTraits $_.Name })
        @{
            Read = -not $A.Save -and -not $A.Forget
            Guide = @(Get-JuicerTuneGuideFindings (Get-JuicerCpuInfo) $gpus (Test-JuicerLaptop) | Where-Object { $_.Title -notlike 'Apunta en Win Juicer*' })
            Check = @(Get-JuicerTuneCheck); Record = (Read-JuicerTuneRecord); Watch = (Test-JuicerTuneWatch)
        }
    }
    Measure    = {
        $Sync.Status = 'Midiendo arranque, procesos y memoria…'
        @{ Findings = @(Invoke-JuicerMeasure -Reset:([bool]$A.Reset)) }
    }
    Audit      = {
        $f = @(Get-JuicerAudit -OnSection { param($n) $Sync.Status = "Revisando: $n…" })
        # Compared with the last one, and noted for the next: only a review the person asked for, even
        # if it was one of Win Juicer's own that was already under way (Start-JuicerGuiAudit).
        $trend = ''
        if ($Sync.AuditAsked) {
            Enter-JuicerGuiChange $Sync
            try { $trend = [string](Update-JuicerAuditState -Findings $f) } finally { $Sync.Mutating = $false }
        }
        @{ Findings = $f; Trend = $trend; Asked = [bool]$Sync.AuditAsked }
    }
    # Up to the router and up to the internet: it only sends pings, and keeps nothing.
    Connection = {
        $r = Invoke-JuicerConnectionTest -OnStatus { param($t) $Sync.Status = $t }
        @{ Findings = @($r.Findings) }
    }
    Run        = {
        $tweaks = @()
        foreach ($id in @($A.Ids)) { $t = Resolve-JuicerJournalTweak $id; if ($t) { $tweaks += $t } }
        foreach ($n in @($A.Apps)) { $app = Find-JuicerDebloatApp $n; if ($app) { $tweaks += New-JuicerAppxTweak $app } }
        if ($A.Dns) { $tweaks += New-JuicerDnsTweak $A.Dns }
        foreach ($g in @($A.Games)) {
            $tweaks += switch ($g.Kind) {
                'defender' { New-JuicerDefenderTweak $g.Path $g.Launcher }
                'gpu' { New-JuicerGpuTweak $g.Path }
                'prioridad' { New-JuicerPriorityTweak $g.Path }
            }
        }
        $results = @()
        $rp = $null
        if ($A.RestorePoint -and -not $A.Simulate -and $tweaks.Count -gt 0) {
            $Sync.Status = 'Creando punto de restauración…'
            $rp = New-JuicerRestorePoint
            # Windows did not make it and something Extremo is on the list: nothing is applied until the
            # person says so. Only the window can ask, and it starts this again without the restore point.
            $ask = Format-JuicerNoRestorePointConfirm $rp $tweaks
            if ($ask) {
                $again = $A.Clone()
                $again.Remove('Hw')
                $again.RestorePoint = $false
                return @{ NeedsConfirm = $ask; Arguments = $again }
            }
        }
        $i = 0
        $Sync.Steps = $tweaks.Count
        foreach ($t in $tweaks) {
            $i++
            $Sync.Step = $i
            $Sync.Status = "($i/$($tweaks.Count)) $($t.Title)"
            $results += Invoke-JuicerTweak $t -Simulate:([bool]$A.Simulate)
        }
        $toggles = @($A.Toggles | Where-Object { $_ })
        foreach ($tg in $toggles) {
            $t = Find-JuicerTweak $tg.Id
            if ($t) { $Sync.Status = $t.Title; $results += @(Set-JuicerToggle $t ([bool]$tg.On)) }
        }
        $undo = @($A.Undo | Where-Object { $_ })
        $journal = $null
        if ($undo.Count -gt 0) { $journal = Read-JuicerJournalSafe }
        # Undo-JuicerEntry: a game that is open keeps its cap until it closes («Pendiente»).
        if ($undo.Count -gt 0) { $Sync.Step = 0; $Sync.Steps = $undo.Count }
        foreach ($id in $undo) {
            $Sync.Step++
            $entry = Get-JuicerJournalEntry $journal $id
            $Sync.Status = 'Deshaciendo: ' + $(if ($entry -and $entry.Title) { $entry.Title } else { $id })
            $results += Undo-JuicerEntry $id
        }
        # The caps the driver wiped (the window's «Volver a aplicarlos»): a game that is open waits for it to close.
        $wiped = @($A.FpsExes | Where-Object { $_ })
        if ($wiped.Count -gt 0 -and -not $A.Simulate) { $Sync.Status = 'Volviendo a poner el límite de FPS…'; $results += @(Restore-JuicerWipedFpsLimits -Exe $wiped) }
        $Sync.Status = 'Comprobando el estado…'
        # One preference touches one tweak: only that one is read again. The whole catalog, a while after
        # the last click (see Complete-JuicerGuiRun).
        $only = $toggles.Count -gt 0 -and $tweaks.Count -eq 0 -and $undo.Count -eq 0 -and $wiped.Count -eq 0
        $snapshot = if ($only) { Get-JuicerGuiSnapshot -Ids @($toggles | ForEach-Object { [string]$_.Id }) } else { Get-JuicerGuiSnapshot -SkipChanges }
        # Only: just preferences. Undo: what the games that were open are waiting for is an undo.
        @{
            Results  = @($results | ForEach-Object { @{ Id = $_.Id; Title = $_.Title; Outcome = $_.Outcome; Message = $_.Message; Reboot = $_.Reboot; Changes = @($_.Changes) } })
            Rp       = $rp
            Snapshot = $snapshot
            Pending  = $(if (@($results | Where-Object { $_.Outcome -eq 'Pendiente' }).Count -gt 0) { Get-JuicerGuiPending })
            Only     = $only
            Undo     = $undo.Count -gt 0
        }
    }
    # The tasks that go on by themselves after undoing everything: asked before and after.
    ActiveTasks = { @{ Tasks = @(Get-JuicerActiveTasks) } }
    # Out of the journal without reinstalling them: nothing changes in Windows.
    ForgetApp  = {
        foreach ($id in @($A.Ids)) { [void](Clear-JuicerRemovedApp -Id $id) }
        @{ Ids = @($A.Ids) }
    }
    TasksOff   = {
        $Sync.Status = 'Quitando las tareas…'
        @{ Stuck = @(Disable-JuicerActiveTasks @($A.Tasks)); Upkeep = [bool](Test-JuicerUpkeep) }
    }
    # What would go and what would stay. Without the journal nothing can be undone, so nothing may go.
    UninstallPlan = {
        $Sync.Status = 'Mirando qué hay que quitar…'
        try { @{ Plan = (Get-JuicerUninstallPlan); Error = '' } } catch { @{ Plan = $null; Error = [string]$_.Exception.GetBaseException().Message } }
    }
    # Pending only if it stopped halfway: once it is done, there is no Win Juicer to ask about.
    Uninstall  = {
        $Sync.Status = 'Deshaciendo tus cambios y quitando Win Juicer…'
        $r = Invoke-JuicerUninstall -KeepRecords:([bool]$A.Keep)
        $waiting = @()
        if (-not $r.Ok) { $waiting = Get-JuicerGuiPending }
        @{ Ok = [bool]$r.Ok; Message = [string]$r.Message; Results = @($r.Results); Pending = $waiting }
    }
    Debloat    = {
        $Sync.Status = 'Leyendo las apps instaladas…'
        @{ Apps = @(Get-JuicerDebloatState (Get-JuicerHardwareProfile)); Snapshot = (Get-JuicerGuiSnapshot -SkipChanges) }
    }
    Startup    = {
        $r = @()
        if ($A.Item) { $r = @(Set-JuicerStartupItem $A.Item ([bool]$A.Enable)) }
        foreach ($i in @($A.Disable)) { $Sync.Status = "Desactivando $($i.Name)…"; $r += Set-JuicerStartupItem $i $false }
        @{ Items = @(Get-JuicerStartupReview); Results = @($r | ForEach-Object { @{ Id = $_.Id; Title = $_.Title; Outcome = $_.Outcome; Message = $_.Message; Reboot = $_.Reboot } }) }
    }
    Games      = {
        $Sync.Status = 'Buscando bibliotecas de juegos…'
        $journal = Read-JuicerJournalSafe
        $libs = @(foreach ($l in @(Get-JuicerGameLibraries)) {
                @{ Path = $l.Path; Launcher = $l.Launcher; State = (Get-JuicerTweakState (New-JuicerDefenderTweak $l.Path $l.Launcher) $journal).State }
            })
        Enter-JuicerGuiChange $Sync
        try { [void](Invoke-JuicerPacerPending) } catch { Write-JuicerLog "No se pudo poner lo que esperaba a cerrar un juego: $_" } finally { $Sync.Mutating = $false }
        $Sync.Status = 'Buscando tus juegos…'
        $games = @(Get-JuicerGuiCheckedGames $Sync)
        $Sync.Status = 'Leyendo el monitor y el frame pacer…'
        $lim = Get-JuicerGuiLimiter
        Enter-JuicerGuiChange $Sync
        try { $safety = Get-JuicerGuiSafety $games } finally { $Sync.Mutating = $false }
        @{ Libraries = $libs; Limiter = $lim; Games = $games; Upkeep = (Test-JuicerUpkeep); Safety = $safety; Pending = (Get-JuicerGuiPending) }
    }
    Upkeep     = {
        if ($A.On) { $Sync.Status = 'Copiando Win Juicer a Program Files y creando la tarea…'; Register-JuicerUpkeep } else { Unregister-JuicerUpkeep }
        @{ Upkeep = (Test-JuicerUpkeep) }
    }
    # Sizing the folders (without deleting anything) can take a few seconds: never on the UI thread.
    CleanupPreview = {
        $Sync.Status = 'Calculando cuánto se liberaría…'
        @{ Lines = @(Format-JuicerCleanupPreview (Get-JuicerCleanupPreview)) }
    }
    # What to say before two of the maintenance buttons. Both ask Windows: a disk that is asleep takes
    # its time to answer.
    OptimizeWarning = {
        $Sync.Status = 'Mirando qué discos tienes…'
        @{ Warn = [string](Get-JuicerOptimizeWarning) }
    }
    NetWarning = {
        $Sync.Status = 'Mirando cómo está puesta tu red…'
        @{ Warn = [string](Get-JuicerNetResetWarning) }
    }
    Explorer   = {
        $Sync.Status = 'Reiniciando el Explorador…'
        $back = [bool](Restart-JuicerExplorer)
        @{ Back = $back; Help = $(if ($back) { '' } else { Get-JuicerExplorerHelp }) }
    }
    GamePage   = {
        $Sync.Status = "Leyendo $($A.Game.Name)…"
        @{ Page = (Get-JuicerGuiGamePage $A.Game) }
    }
    GameAction = {
        $g = $A.Game
        $exe = [string]$g.ExeName
        $r = @()
        switch ($A.Action) {
            'Optimizar' { $r = @(Invoke-JuicerGameSetup @($g) 'Recomendado' -Force) }
            'Prudente' { $r = @(Set-JuicerPacerMinimal $exe ([bool]$A.Value)) }
            'Quitar' { $r = @(Invoke-JuicerGameSetup @($g) 'Quitar') }
            'PacerOn' { $r = @(Add-JuicerFpsLimit $exe 0) }
            'PacerOff' { $r = @(Remove-JuicerFpsLimit $exe) }
            'Prioridad' { $r = @(Set-JuicerPacerPriority $exe ([string]$A.Value)) }
            'Fps' { $r = @(Set-JuicerPacerFps $exe ([int]$A.Value)) }
            'GpuOn' { $r = @(Invoke-JuicerTweak (New-JuicerGpuTweak $g.Exe)) }
            'GpuOff' { $r = @(Undo-JuicerTweak ('juego:gpu:' + ([string]$g.Exe).ToLowerInvariant())) }
            'PrioOn' { $r = @(Invoke-JuicerTweak (New-JuicerPriorityTweak $g.Exe)) }
            'PrioOff' { $r = @(Undo-JuicerTweak "juego:prioridad:$exe") }
            'Ocultar' { Set-JuicerGameHidden $g.Id $true; $g.Hidden = $true }
            'Mostrar' { Set-JuicerGameHidden $g.Id $false; $g.Hidden = $false }
            'Exe' {
                Set-JuicerGameExe $g.Id ([string]$A.Value)
                $g.Exe = [string]$A.Value
                $g.ExeName = (Split-Path -Leaf $g.Exe).ToLowerInvariant()
            }
        }
        @{
            Page = (Get-JuicerGuiGamePage $g); Pending = (Get-JuicerGuiPending); Action = [string]$A.Action
            Applied = $(if ($A.Action -in 'Optimizar', 'PacerOn', 'Fps', 'Prioridad', 'Prudente') { Format-JuicerPacerApplied $exe } else { '' })
            Results = @($r | Where-Object { $_ -is [hashtable] -and $_.Outcome } | ForEach-Object { @{ Id = $_.Id; Title = $_.Title; Outcome = $_.Outcome; Message = $_.Message; Reboot = $_.Reboot } })
        }
    }
    GameMeasure = {
        $f = @(Invoke-JuicerFrameCapture -Seconds $(if ($A.Seconds) { [int]$A.Seconds } else { 60 }) -Delay 10 -Process $A.Game.ExeName -OnStatus { param($t) $Sync.Status = $t })
        @{ Findings = $f; Page = (Get-JuicerGuiGamePage $A.Game); Pending = (Get-JuicerGuiPending) }
    }
    # Measures and proposes: the proposal is in the findings, and nothing is applied until the person accepts (GameCalApply).
    # A game without its pace gets it first (now, or when it closes): the one thing here that changes something, so it
    # goes apart, and cancelling or closing never cuts it.
    GameCalibrate = {
        $exe = [string]$A.Game.ExeName
        $m = Get-JuicerPrimaryMonitor
        if (-not $m) { throw 'No se pudo leer la pantalla.' }
        if (-not @(Get-JuicerFpsLimits | Where-Object { $_.Exe -eq $exe -and $_.Fps })) {
            $Sync.Status = "Poniendo el frame pacer a $exe…"
            Enter-JuicerGuiChange $Sync
            try { $r = @(Add-JuicerFpsLimit $exe 0 $m) } finally { $Sync.Mutating = $false }
            $Sync.Wrote = @($r | Where-Object { $_.Outcome -in 'Aplicado', 'Pendiente' }).Count -gt 0
        }
        $f = @(Invoke-JuicerPacerCalibration -Exe $exe -Seconds $(if ($A.Seconds) { [int]$A.Seconds } else { 60 }) -Delay 10 -Monitor $m -OnStatus { param($t) $Sync.Status = $t })
        @{ Findings = $f; Page = (Get-JuicerGuiGamePage $A.Game); Pending = (Get-JuicerGuiPending) }
    }
    GameCalApply = {
        $Sync.Mutating = $true
        try { $f = @(Save-JuicerPacerCalibration $A.Proposal) } finally { $Sync.Mutating = $false }
        @{ Findings = $f; Proposal = $A.Proposal; Page = (Get-JuicerGuiGamePage $A.Game); Pending = (Get-JuicerGuiPending) }
    }
    # The game measured at the new cap: it may put the old one back (a raise that did not hold), so it counts as a change.
    GameVerify = {
        $Sync.Mutating = $true
        try { $v = Invoke-JuicerPacerVerify $A.Proposal -Seconds 45 -Delay 10 -OnStatus { param($t) $Sync.Status = $t } } finally { $Sync.Mutating = $false }
        @{ Findings = @($v.Findings); Decision = $v.Decision; Next = $v.NextProposal; Page = (Get-JuicerGuiGamePage $A.Game); Pending = (Get-JuicerGuiPending) }
    }
    # Turning the content protection on, raising it or blocking a site for
    # good: there is no work item that turns it off, lowers it or unblocks.
    Shield     = {
        $Sync.Mutating = $true
        $r = @()
        $added = @()
        try {
            if ($A.Block) { $added = @(Add-JuicerShieldBlock $A.Block) } else { $r = @(Enable-JuicerShield -Level ([int]$A.Level)) }
        } finally {
            $Sync.Mutating = $false
        }
        @{ Fixed = $r; Added = $added; Info = (Get-JuicerShieldInfo) }
    }
    # NVIDIA's profile store from Win Juicer's copy: it writes ProgramData, so it counts as a change.
    NvRestore = {
        $Sync.Mutating = $true
        try { $r = Restore-JuicerNvProfiles } finally { $Sync.Mutating = $false }
        @{ Restore = $r }
    }
    # Whether the protection really filters here: reads only.
    ShieldCheck = { @{ Checks = @(Get-JuicerShieldCheck) } }
    # What waited for a game to close, now that it has.
    PacerPending = {
        $r = @()
        # Busy for a moment: it is still on the list, and is tried again in a few seconds.
        try { $r = @(Invoke-JuicerPacerPending) } catch { Write-JuicerLog "No se pudo poner lo que esperaba a cerrar un juego: $_" }
        $Sync.Status = 'Buscando tus juegos…'
        $games = @(Get-JuicerGuiGameList)
        @{
            Games = $games; Limiter = (Get-JuicerGuiLimiter); Pending = (Get-JuicerGuiPending)
            Results = @($r | Where-Object { $_ -is [hashtable] -and $_.Outcome } | ForEach-Object { @{ Id = $_.Id; Title = $_.Title; Outcome = $_.Outcome; Message = $_.Message; Reboot = $_.Reboot } })
        }
    }
    # Covers: id -> cover. Offline and Unknown: without internet, and the ones not looked for because of it.
    Covers     = {
        $list = @($A.Games)
        $Sync.Status = 'Buscando portadas de {0}…' -f $(if ($list.Count -eq 1) { [string]$list[0].Name } else { "$($list.Count) juegos" })
        $r = Get-JuicerCoverBatch $list -NoDownload:([bool]$A.NoDownload)
        $r.NoDownload = [bool]$A.NoDownload
        $r
    }
    GameSetup  = {
        $r = @()
        switch ($A.What) {
            'SetExe' { Set-JuicerGameExe $A.Id $A.Exe }
            'Add' { [void](Add-JuicerCustomGame $A.Exe) }
            'Refresh' { }
            default {
                $Sync.Status = 'Configurando tus juegos…'
                $r = @(Invoke-JuicerGameSetup @($A.Games) $A.What ([int]$A.Fps))
            }
        }
        $Sync.Status = 'Buscando tus juegos…'
        $games = @(Get-JuicerGuiCheckedGames $Sync)
        # Searching again only reads, but this may take its changes away from a game that fails.
        Enter-JuicerGuiChange $Sync
        try { $safety = Get-JuicerGuiSafety $games } finally { $Sync.Mutating = $false }
        @{
            Games = $games; Limiter = (Get-JuicerGuiLimiter); Safety = $safety; Pending = (Get-JuicerGuiPending)
            Results = @($r | Where-Object { $_ } | ForEach-Object { @{ Id = $_.Id; Title = $_.Title; Outcome = $_.Outcome; Message = $_.Message; Reboot = $_.Reboot } })
        }
    }
    Limiter    = {
        $r = @()
        if ($A.Engine) { $Sync.Status = 'Cambiando el motor del frame pacer…'; $r += @(Set-JuicerPacerEngine $A.Engine) }
        if ($A.Priority) { $Sync.Status = "Cambiando la prioridad de $($A.Priority.Exe)…"; $r += @(Set-JuicerPacerPriority $A.Priority.Exe $A.Priority.Priority) }
        if ($A.Forget) { Clear-JuicerPacerCalibration; $A.Recalc = $true }
        if ($A.Recalc) { $Sync.Status = 'Recalculando los ritmos…'; $r += @(Update-JuicerFpsLimits) }
        foreach ($exe in @($A.Add)) { $Sync.Status = "Poniendo el frame pacer a $exe…"; $r += Add-JuicerFpsLimit $exe ([int]$A.Fps) }
        foreach ($id in @($A.Remove | Where-Object { $_ })) { $Sync.Status = "Quitando $id…"; $r += Undo-JuicerEntry $id }
        @{ Limiter = (Get-JuicerGuiLimiter); Pending = (Get-JuicerGuiPending); Results = @($r | ForEach-Object { @{ Id = $_.Id; Title = $_.Title; Outcome = $_.Outcome; Message = $_.Message; Reboot = $_.Reboot } }) }
    }
    MonitorMode = {
        $m = Get-JuicerPrimaryMonitor
        if (-not $m) { throw 'No se pudo leer el monitor.' }
        [void](Set-JuicerMonitorMode $m $A.Mode)
        @{ Limiter = (Get-JuicerGuiLimiter) }
    }
    # Yes, no, or back to what its name says.
    MonitorOled = {
        $m = Get-JuicerPrimaryMonitor
        if (-not $m) { throw 'No se pudo leer el monitor.' }
        $said = if ($A.Oled -eq 'Si') { $true } elseif ($A.Oled -eq 'No') { $false } else { $null }
        [void](Set-JuicerMonitorOled $m $said)
        @{ Limiter = (Get-JuicerGuiLimiter) }
    }
    Installed  = {
        $Sync.Status = 'Preguntando a winget qué está instalado…'
        @{ Installed = (Get-JuicerWingetInstalled); Winget = (Test-JuicerWinget) }
    }
    # Only the state of each tweak: refreshes the lists after a task that failed halfway. With Changes,
    # also what each one would change (F5).
    Snapshot   = {
        $Sync.Status = 'Comprobando el estado…'
        @{ Snapshot = (Get-JuicerGuiSnapshot -SkipChanges:(-not $A.Changes)) }
    }
    Restore    = {
        $Sync.Status = 'Creando punto de restauración…'
        @{ Rp = (New-JuicerRestorePoint) }
    }
}

# For the bodies, before each change nobody has just asked for (what is put right on opening): while
# Mutating is on, closing the window waits. If it is already closing, the change waits instead, to see
# whether it closes in the end: the window sets Closing (or Cancel) and only then looks at Mutating,
# and this does it the other way round, so one of the two always sees the other.
function Enter-JuicerGuiChange {
    param([Parameter(Mandatory)][hashtable]$Sync)
    while ($true) {
        $Sync.Mutating = $true
        if (-not $Sync.Closing -and -not $Sync.Cancel) { return }
        $Sync.Mutating = $false
        Start-Sleep -Milliseconds 100
    }
}

# The games waiting for a change until they close, as a list; null when it cannot be told now
# (another program has frame-pacer.json open): then what the window knew still holds.
function Get-JuicerGuiPending {
    try { , @(Get-JuicerPacerPending) } catch { Write-JuicerLog "No se sabe qué juegos esperan: $_"; $null }
}

# The list of games, and then what was set on an .exe that is no longer the game's: only listing them
# tells which one that is. If something moved, the list is read again with it in its place.
function Get-JuicerGuiCheckedGames {
    param([Parameter(Mandatory)][hashtable]$Sync)
    $games = @(Get-JuicerGuiGameList)
    $moved = @()
    Enter-JuicerGuiChange $Sync
    try { $moved = @(Repair-JuicerGameSetups) } catch { Write-JuicerLog "No se pudo poner al día lo de los juegos: $_" } finally { $Sync.Mutating = $false }
    if (@($moved | Where-Object { $_ -is [hashtable] -and $_.Outcome -in 'Aplicado', 'Deshecho', 'Pendiente' }).Count -gt 0) { $games = @(Get-JuicerGuiGameList) }
    $games
}

# The tweaks to read again after changing those: themselves and, as they all live in the one power
# plan, the rest of energia.*. No other two tweaks of the catalog share a setting (see Catalog.Tests).
function Get-JuicerGuiNearIds {
    param([string[]]$Ids, [object[]]$Catalog)
    $energy = @($Ids | Where-Object { $_ -like 'energia.*' }).Count -gt 0
    @($Catalog | Where-Object { $Ids -contains $_.Id -or ($energy -and $_.Id -like 'energia.*') } | ForEach-Object { [string]$_.Id })
}

# What the window keeps when a task brings a new reading: what it did not read (the details of each
# tweak and, when it was only a few of them, everything else) stays as it was.
function Merge-JuicerGuiSnapshot {
    param([hashtable]$Old, [Parameter(Mandatory)][hashtable]$New)
    if (-not $Old) { $Old = @{} }
    $out = $New.Clone()
    if (-not $New.Changes -or $New.Changes.Count -eq 0) { $out.Changes = $(if ($Old.Changes) { $Old.Changes } else { @{} }) }
    if (-not $New.Partial) { return $out }
    $states = @{}
    foreach ($from in $Old.States, $New.States) { if ($from) { foreach ($id in $from.Keys) { $states[$id] = $from[$id] } } }
    $out.States = $states
    # A preference that has just been clicked is no longer something Windows undid.
    $clicked = @($New.Ids)
    $out.Drift = @($Old.Drift | Where-Object { $_ -and $clicked -notcontains ([string]$_.Id).TrimEnd('!') })
    $out.Dns = @($Old.Dns | Where-Object { $_ })
    $out.SystemRestoreOff = $Old.SystemRestoreOff
    foreach ($k in 'Partial', 'Ids') { $out.Remove($k) }
    $out
}

# Everything the window shows about the catalog's state, as plain data.
# -SkipChanges leaves the line-by-line details for later (the first draw does not need them).
# -Ids: only those tweaks, marked Partial (see Merge-JuicerGuiSnapshot).
function Get-JuicerGuiSnapshot {
    param([switch]$SkipChanges, [string[]]$Ids = @())
    $journal = Read-JuicerJournalSafe
    $states = @{}
    # The whole state of each tweak (with its pending actions), for the drift check below.
    $full = @{}
    $catalog = @(Get-JuicerCatalog)
    $partial = $Ids.Count -gt 0
    if ($partial) {
        $near = @(Get-JuicerGuiNearIds $Ids $catalog)
        $catalog = @($catalog | Where-Object { $near -contains $_.Id })
    }
    foreach ($t in $catalog) {
        $s = Get-JuicerTweakState $t $journal
        $full[$t.Id] = $s
        $inv = $null
        $why = ''
        if ($t.Off) {
            $inverse = Get-JuicerInverseTweak $t
            $is = Get-JuicerTweakState $inverse $journal
            $full[$inverse.Id] = $is
            $inv = $is.State
            $why = [string]$is.Reason
        }
        $states[$t.Id] = @{ State = $s.State; Reason = $s.Reason; Undoable = $s.Undoable; Inverse = $inv; InverseReason = $why }
    }
    if ($partial) { return @{ States = $states; Dns = @(); Changes = @{}; Drift = @(); Partial = $true; Ids = @($Ids) } }
    $dns = @()
    try { $dns = @(Get-JuicerCurrentDns) } catch { Write-JuicerLog "Sin DNS actual: $_" }
    # What Windows has undone since Win Juicer applied it, for the card on Empezar. Plain data
    # only: the tweaks themselves carry script blocks that must not cross runspaces.
    $drift = @()
    try { $drift = @(Get-JuicerDrift $journal -States $full | ForEach-Object { @{ Id = $_.Id; Title = $_.Title; State = $_.State; Level = $_.Level; Kind = [string]$_.Kind; Exe = [string]$_.Exe } }) } catch { Write-JuicerLog "No se pudo revisar lo que Windows ha deshecho: $_" }
    @{ States = $states; Dns = $dns; Changes = $(if ($SkipChanges) { @{} } else { Get-JuicerTweakChanges }); Drift = $drift; SystemRestoreOff = [bool](Test-JuicerSystemRestoreOff) }
}

# What each tweak changes, line by line, for the details pane: computed in
# the background, since a few read this PC to know (the network adapters).
function Get-JuicerTweakChanges {
    $out = @{}
    foreach ($t in (Get-JuicerCatalog)) {
        try {
            # Assigned first: Resolve-JuicerActions hands the list over whole.
            $acts = Resolve-JuicerActions $t
            $out[$t.Id] = @($acts | ForEach-Object { Format-JuicerAction $_ })
        } catch {
            $out[$t.Id] = @("(no se pudo leer: $_)")
        }
    }
    $out
}

# --- The queue -----------------------------------------------------------------------
#
# One task at a time; what arrives meanwhile waits its turn instead of being dropped. A mistake here
# is a change applied that nobody asked for, or in another order than the one it was asked in: so the
# rules are functions of what they are given and nothing else, and tests/Ventana.Tests.ps1 goes
# through them one by one.

# Whether each work changes Windows, or something of Win Juicer's that the person could lose: false,
# true, or the arguments with which it does. What reads is false even if it puts something right on
# its way (Extras, Games, GameCalibrate, searching for the games again) or notes something down (Audit):
# that says so itself, step by step, with Sync.Mutating.
$script:GuiWorkWrites = @{
    Init = $false; Extras = $false; Update = $false; Ready = $false; Audit = $false; Measure = $false; Debloat = $false; Installed = $false
    Snapshot = $false; Games = $false; GamePage = $false; Covers = $false; ShieldCheck = $false; ActiveTasks = $false
    CleanupPreview = $false; OptimizeWarning = $false; NetWarning = $false; UninstallPlan = $false; Connection = $false
    Frames = $false; GameMeasure = $false; GameCalibrate = $false
    CopyUpdate = $true; Run = $true; TasksOff = $true; ForgetApp = $true; Restore = $true; Explorer = $true
    GameAction = $true; GameSetup = $true; GameCalApply = $true; GameVerify = $true; PacerPending = $true
    Limiter = $true; Upkeep = $true; MonitorMode = $true; MonitorOled = $true; Shield = $true; NvRestore = $true; Uninstall = $true
    Startup = @('Item', 'Disable'); FineTune = @('Save', 'Forget')
}

# What can be stopped halfway: only what reads. Never what applies, undoes, restores or installs, nor
# anything of the content protection.
$script:CancellableWork = 'Frames', 'GameMeasure', 'GameCalibrate', 'Installed', 'Audit', 'CleanupPreview', 'Connection'
# The ones that take a minute or two with the person playing.
$script:MeasureWork = 'Frames', 'GameMeasure', 'GameCalibrate'

function Test-JuicerGuiMutating {
    param([string]$Work, [hashtable]$Arguments)
    # One that is not on the list counts as a change: at worst it is waited for.
    if (-not $script:GuiWorkWrites.ContainsKey($Work)) { return $true }
    $writes = $script:GuiWorkWrites[$Work]
    # The same works, asked only to look: simulating, or searching for the games again.
    if ($Arguments -and (($Work -eq 'Run' -and $Arguments.Simulate) -or ($Work -eq 'GameSetup' -and $Arguments.What -eq 'Refresh'))) { return $false }
    if ($writes -is [bool]) { return $writes }
    if ($Arguments) { foreach ($name in $writes) { if ($Arguments[$name]) { return $true } } }
    $false
}

# One of the changes the person asked for, waiting. (The quiet ones are Win Juicer's own.)
function Test-JuicerGuiAskedChange {
    param([Parameter(Mandatory)][hashtable]$Item)
    -not $Item.Quiet -and (Test-JuicerGuiMutating $Item.Work $Item.Arguments)
}

# Puts an item @{ Status; Work; Arguments; Done; Failed; Quiet; First; Key } in its place:
#
# - First (what is on screen: a game's page and its controls) goes ahead, behind the other First ones:
#   two clicks run in the order they were made.
# - What the person asked for goes before the quiet work nobody is waiting for, which goes last.
# - A change never overtakes another change asked for earlier, First or not.
# - The same Key again replaces the one waiting, going to its own place and not to the old one's. A
#   reading, always. A change, only if nothing else was asked for in between: on, «Quitar» and on
#   again are three things. It takes nothing away from what is already running.
function Add-JuicerGuiQueueItem {
    param([Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.ArrayList]$Queue, [Parameter(Mandatory)][hashtable]$Item)
    if ($Item.Key) {
        $change = Test-JuicerGuiAskedChange $Item
        for ($i = $Queue.Count - 1; $i -ge 0; $i--) {
            $old = $Queue[$i]
            if ([string]$old.Key -eq [string]$Item.Key) {
                # Somebody waits for it as much as before.
                if ($old.First) { $Item.First = $true }
                if (-not $old.Quiet) { $Item.Quiet = $false }
                $Queue.RemoveAt($i)
            } elseif ($change -and -not $old.Quiet) {
                break
            }
        }
    }
    $change = Test-JuicerGuiAskedChange $Item
    $at = $Queue.Count
    if ($Item.First) {
        $at = 0
        while ($at -lt $Queue.Count -and $Queue[$at].First) { $at++ }
    } elseif (-not $Item.Quiet) {
        for ($i = 0; $i -lt $Queue.Count; $i++) { if ($Queue[$i].Quiet -and -not $Queue[$i].First) { $at = $i; break } }
    }
    if ($change) {
        for ($i = $Queue.Count - 1; $i -ge $at; $i--) { if (Test-JuicerGuiAskedChange $Queue[$i]) { $at = $i + 1; break } }
    }
    $Queue.Insert($at, $Item)
}

# A preference clicked while others wait: added to them, so three clicks are one task, and the same
# one again keeps the last answer. Only if they are the last change waiting: with another one behind
# them, this one goes behind that. True when it was added.
function Add-JuicerGuiToggle {
    param([Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.ArrayList]$Queue, [Parameter(Mandatory)][string]$Id, [bool]$On)
    for ($i = $Queue.Count - 1; $i -ge 0; $i--) {
        if (-not (Test-JuicerGuiAskedChange $Queue[$i])) { continue }
        if ([string]$Queue[$i].Key -ne 'preferencias') { return $false }
        $rest = @($Queue[$i].Arguments.Toggles | Where-Object { $_ -and $_.Id -ne $Id })
        $Queue[$i].Arguments.Toggles = @($rest + @{ Id = $Id; On = $On })
        return $true
    }
    $false
}

# What the preferences waiting will leave each one at (id -> on): the boxes show that and not the
# state read before, or a click would seem to have been undone.
function Get-JuicerGuiQueuedToggles {
    param([Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.ArrayList]$Queue)
    $on = @{}
    foreach ($q in $Queue) { if ($q.Work -eq 'Run' -and $q.Arguments) { foreach ($t in @($q.Arguments.Toggles | Where-Object { $_ })) { $on[[string]$t.Id] = [bool]$t.On } } }
    $on
}

# Whether the same thing on the same game is already the last one asked for it, waiting or under way: a
# double click. With anything else asked for that game in between, it is not.
function Test-JuicerGuiRepeated {
    param([Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.ArrayList]$Queue, [string]$GameId, [string]$Action, $Value, [hashtable]$Running)
    $asked = @(if ($Running) { $Running }) + @($Queue)
    for ($i = $asked.Count - 1; $i -ge 0; $i--) {
        $a = $asked[$i].Arguments
        if (-not $a) { continue }
        # What is done to all the games is done to this one too.
        if ($asked[$i].Work -eq 'GameSetup') { return $false }
        if ($asked[$i].Work -ne 'GameAction' -or [string]$a.Game.Id -ne $GameId) { continue }
        return ([string]$a.Action -eq $Action -and [string]$a.Value -eq [string]$Value)
    }
    $false
}

# What the status bar adds while something the person asked for waits; '' when nothing does.
function Format-JuicerGuiWaiting {
    param([Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.ArrayList]$Queue)
    $asked = @($Queue | Where-Object { $_ -and -not $_.Quiet })
    if ($asked.Count -eq 0) { return '' }
    if ($asked.Count -gt 1) { return "  ·  En espera: $($asked.Count) cosas" }
    "  ·  En espera: $(([string]$asked[0].Status).TrimEnd('…', '.'))"
}

# --- Closing the window --------------------------------------------------------------

# What to do now that the window is asked to close, from what there is this instant. Answered: the Kind
# of what has already been asked. It is called again after each answer, because while a question is on
# screen the work goes on: the measurement may have ended and a change started.
# @{ Action = 'Refuse' | 'Ask' | 'Notice' | 'Close'; Kind; Text }
function Get-JuicerGuiCloseDecision {
    param([string]$Work, [bool]$Running, [bool]$Mutating, [int]$Waiting, [string[]]$Pending = @(), [string[]]$Answered = @())
    if ($Running -and $Mutating) {
        return @{ Action = 'Refuse'; Kind = 'Cambio'; Text = 'Win Juicer está aplicando cambios. Espera a que termine para cerrar: cortarlo a medias dejaría el cambio en curso a medio hacer.' }
    }
    # A measurement changes nothing, so it does not hold the window for up to two minutes, but closing throws it away.
    if ($Running -and $script:MeasureWork -contains $Work -and $Answered -notcontains 'Medida') {
        return @{ Action = 'Ask'; Kind = 'Medida'; Text = 'Hay una medición en marcha: si cierras ahora se pierde. ¿Cerrar igualmente?' }
    }
    if ($Waiting -gt 0 -and $Answered -notcontains 'Cola') {
        $what = if ($Waiting -eq 1) { 'Hay 1 cambio esperando su turno: si cierras ahora, no se aplicará' } else { "Hay $Waiting cambios esperando su turno: si cierras ahora, no se aplicarán" }
        return @{ Action = 'Ask'; Kind = 'Cola'; Text = "$what. ¿Cerrar igualmente?" }
    }
    $games = @($Pending | Where-Object { $_ })
    if ($games.Count -gt 0 -and $Answered -notcontains 'Pendiente') {
        return @{ Action = 'Notice'; Kind = 'Pendiente'; Text = "Hay un cambio del frame pacer esperando a que cierres $($games -join ', '). No se pierde: se aplicará la próxima vez que abras Win Juicer, o al iniciar sesión si tienes marcado «Optimizar automáticamente los juegos que instale»." }
    }
    @{ Action = 'Close'; Kind = ''; Text = '' }
}

# The decision for the window as it is. Sync.Mutating last: see Enter-JuicerGuiChange.
function Get-JuicerGuiCloseState {
    param([string[]]$Answered = @())
    $t = $script:Gui.Task
    $running = [bool]($t -and -not $t.Handle.IsCompleted)
    $change = $running -and ((Test-JuicerGuiMutating $t.Work $t.Arguments) -or $script:Gui.Sync.Mutating)
    Get-JuicerGuiCloseDecision -Work $(if ($t) { $t.Work } else { '' }) -Running $running -Mutating $change -Answered $Answered `
        -Waiting (@($script:Gui.Queue | Where-Object { Test-JuicerGuiAskedChange $_ }).Count) -Pending @($script:Gui.Pending | ForEach-Object { [string]$_ })
}

# Whether the window may close, asking what has to be asked. While it asks (Closing) nothing new
# starts: what ends does not take the next one off the queue, and the bodies stop before their next
# change. If it stays open, everything goes on where it was.
function Test-JuicerGuiMayClose {
    if ($script:Gui.Closing) { return $false }
    $script:Gui.Closing = $true
    $script:Gui.Sync.Closing = $true
    $close = $false
    try {
        $answered = @()
        while ($true) {
            $d = Get-JuicerGuiCloseState $answered
            if ($d.Action -eq 'Close') { $close = $true; break }
            if ($d.Action -eq 'Refuse') { Show-JuicerGuiMessage $d.Text 'Warning' | Out-Null; break }
            if ($d.Action -eq 'Ask' -and -not (Confirm-JuicerGui $d.Text 'Warning' -YesText 'Cerrar' -NoText 'No cerrar')) { break }
            if ($d.Action -eq 'Notice') { Show-JuicerGuiMessage $d.Text | Out-Null }
            $answered += $d.Kind
        }
        # What only reads is stopped, not left behind: a measurement has a program of its own to close.
        $t = $script:Gui.Task
        if ($close -and $t -and -not $t.Handle.IsCompleted -and $script:CancellableWork -contains $t.Work) {
            try {
                [void]$t.PS.BeginStop($null, $null)
                if ($script:MeasureWork -contains $t.Work) { [void]$t.Handle.AsyncWaitHandle.WaitOne(5000) }
            } catch { Write-JuicerLog "No se pudo parar $($t.Work): $_" }
        }
    } finally {
        if (-not $close) {
            $script:Gui.Closing = $false
            $script:Gui.Sync.Closing = $false
            # A later close, for any other reason, must not start the update.
            $script:Gui.UpdateOnClose = $null
            Start-JuicerGuiNext
        }
    }
    $close
}

# The window has closed. What it had to do on opening and could not, because it closed before its turn
# came, is done now: the protection is put right every time Win Juicer opens. And the new version, if
# that is what it closed for.
function Complete-JuicerGuiClose {
    $g = $script:Gui
    if ($g.Spare) { Close-JuicerGuiRunspace $g.Spare.Runspace; $g.Spare = $null }
    if ($g.Opened) {
        if (-not $g.Sync.CopyDone) { try { Update-JuicerCopy } catch { Write-JuicerLog "No se pudo poner al día la copia de Program Files: $_" } }
        if (-not $g.Sync.ShieldDone) { try { [void](Repair-JuicerShield) } catch { Write-JuicerLog "No se pudo revisar la protección: $_" } }
    }
    $update = $g.UpdateOnClose
    $g.UpdateOnClose = $null
    if ($update) {
        try {
            Start-JuicerUpdate $update
        } catch {
            Write-JuicerLog "No se pudo abrir la actualización: $_"
            Show-JuicerGuiMessage "No se pudo abrir la ventana que actualiza Win Juicer: $($_.Exception.GetBaseException().Message)" 'Warning' -NoOwner | Out-Null
        }
    }
}

# --- Running the tasks ---------------------------------------------------------------

function New-JuicerGuiRunspace {
    $rs = [runspacefactory]::CreateRunspace()
    $rs.ApartmentState = 'STA'
    $rs.Open()
    $rs
}

function Get-JuicerGuiImportCode {
    $psm = Join-Path (Split-Path -Parent $PSScriptRoot) 'WinJuicer.psm1'
    "Import-Module '$($psm -replace "'", "''")' -Force"
}

# A session with the module already loaded, for the next task: loading it is most of what a short one
# takes. It is used once and thrown away, like any other, so no task sees what another left behind.
function New-JuicerGuiSpare {
    $rs = New-JuicerGuiRunspace
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript((Get-JuicerGuiImportCode))
    @{ Runspace = $rs; PS = $ps; Handle = $ps.BeginInvoke() }
}

# A session that is no longer needed, closed without waiting for it: Clear-JuicerGuiRunspaces lets go
# of it once it has.
function Close-JuicerGuiRunspace {
    param($Runspace)
    if (-not $Runspace) { return }
    try { $Runspace.CloseAsync() } catch { Write-Verbose "Al cerrar una sesión: $_" }
    if ($null -ne $script:Gui.Used) { [void]$script:Gui.Used.Add($Runspace) }
}

function Clear-JuicerGuiRunspaces {
    if ($null -eq $script:Gui.Used) { return }
    foreach ($rs in @($script:Gui.Used)) {
        if ([string]$rs.RunspaceStateInfo.State -notin 'Closed', 'Broken') { continue }
        $script:Gui.Used.Remove($rs)
        try { $rs.Dispose() } catch { Write-Verbose "Al cerrar una sesión: $_" }
    }
}

# The spare one, if it is ready; null when it is still loading (it stays for the next task) or could
# not load, and then there are no more of them.
function Use-JuicerGuiSpare {
    $spare = $script:Gui.Spare
    if (-not $spare -or -not $spare.Handle.IsCompleted) { return $null }
    $script:Gui.Spare = $null
    $bad = $null
    try {
        [void]$spare.PS.EndInvoke($spare.Handle)
        if ($spare.PS.Streams.Error.Count -gt 0) { $bad = $spare.PS.Streams.Error[0] }
    } catch {
        $bad = $_
    }
    $spare.PS.Dispose()
    if (-not $bad) { return $spare.Runspace }
    Write-JuicerLog "Sin sesión preparada para la próxima tarea: $bad"
    $script:Gui.NoSpare = $true
    Close-JuicerGuiRunspace $spare.Runspace
    $null
}

# Starts a work, or puts it in the queue if there is one running.
# First: ahead of what is queued, for what the user is looking at.
# Quiet: background work or a plain reading, which leaves the buttons usable; what they click
# meanwhile waits for it in the queue.
# Key: what it is about; the same one again replaces the one waiting. Without arguments, the work itself.
# Failed: runs when the work failed (no result) or was cancelled, to undo what the caller set
# up front (a "loaded" flag, a checkbox the user had already flipped).
# Dequeued: its turn has come.
function Start-JuicerGuiTask {
    param([string]$Status, [string]$Work, [hashtable]$Arguments = @{}, [scriptblock]$Done, [switch]$First, [switch]$Quiet, [scriptblock]$Failed, [string]$Key, [switch]$Dequeued)
    $plain = $Arguments.Count -eq 0
    if (-not $Key -and $plain) { $Key = "tarea|$Work" }
    # Not only behind the one running: what a task starts when it ends goes behind what is already
    # waiting, which is what the person asked for meanwhile.
    if ($script:Gui.Task -or $script:Gui.Closing -or (-not $Dequeued -and $script:Gui.Queue.Count -gt 0)) {
        # What the person has just clicked says so, or the click would seem to have done nothing.
        $say = $First -or -not $Quiet
        # The very same reading is under way: it will do.
        $now = $script:Gui.Task
        if ($plain -and $now -and $now.Plain -and $now.Work -eq $Work -and [string]$now.Key -eq $Key -and -not $now.Cancelled -and -not (Test-JuicerGuiMutating $Work $Arguments)) {
            if ($say) { Set-JuicerGuiStatus $Status }
            return
        }
        $item = @{ Status = $Status; Work = $Work; Arguments = $Arguments; Done = $Done; Quiet = [bool]$Quiet; First = [bool]$First; Failed = $Failed; Key = $Key }
        if ($Dequeued) { $script:Gui.Queue.Insert(0, $item) } else { Add-JuicerGuiQueueItem $script:Gui.Queue $item }
        if ($say) { Set-JuicerGuiStatus "$Status (espera a que acabe lo que está en marcha)" }
        return
    }
    # The hardware read once by Init goes to every later task, which would otherwise read it again.
    $pass = $Arguments
    if ($script:Gui.HwOk -and -not $Arguments.ContainsKey('Hw')) { $pass = $Arguments.Clone(); $pass.Hw = $script:Gui.Hw }
    $sync = $script:Gui.Sync
    foreach ($flag in 'Mutating', 'Cancel', 'Wrote') { $sync[$flag] = $false }
    foreach ($mark in 'Loaded', 'Ended') { $sync[$mark] = $null }
    foreach ($count in 'Step', 'Steps') { $sync[$count] = 0 }
    $sync.Status = ''
    $began = [DateTime]::UtcNow
    $import = ''
    $rs = Use-JuicerGuiSpare
    if (-not $rs) {
        $rs = New-JuicerGuiRunspace
        $import = (Get-JuicerGuiImportCode) + "`n"
    }
    $rs.SessionStateProxy.SetVariable('JuicerSync', $sync)
    $rs.SessionStateProxy.SetVariable('JuicerArgs', $pass)
    $body = $script:GuiWork[$Work].ToString()
    $stops = if ($script:CancellableWork -contains $Work) { "`$script:NativeStopsWithTask = `$true`n" } else { '' }
    $code = "$import& (Get-Module WinJuicer) {`nparam(`$Sync, `$A)`n`$Sync.Loaded = [DateTime]::UtcNow`n${stops}if (`$A.Hw) { Set-JuicerHardwareProfileCache `$A.Hw }`n$body`n} `$JuicerSync `$JuicerArgs`n`$JuicerSync.Ended = [DateTime]::UtcNow"
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript($code)
    # A reading leaves the bar as it found it: «Hecho: …» or «Cancelado» may not have been read yet.
    $before = if ($Quiet) { [string]$script:Gui.C.Status.Text } else { '' }
    $script:Gui.Task = @{
        PS = $ps; Runspace = $rs; Handle = $ps.BeginInvoke(); Done = $Done; Work = $Work; Failed = $Failed; Quiet = [bool]$Quiet
        Status = $Status; Arguments = $Arguments; Plain = $plain; Key = $Key; Cancelled = $false; Began = $began; Before = $before
    }
    if ($Quiet) { Set-JuicerGuiStatus $Status } else { Set-JuicerGuiBusy $true $Status }
    Show-JuicerGuiProgress
    $script:Gui.Timer.Start()
}

# Its turn for the next one waiting, if nothing is running and the window is not closing.
function Start-JuicerGuiNext {
    while (-not $script:Gui.Task -and -not $script:Gui.Closing -and $script:Gui.Queue.Count -gt 0) {
        $next = $script:Gui.Queue[0]
        $script:Gui.Queue.RemoveAt(0)
        try {
            Start-JuicerGuiTask $next.Status $next.Work $next.Arguments $next.Done -Quiet:([bool]$next.Quiet) -Failed $next.Failed -Key $next.Key -Dequeued
        } catch {
            # Not even started: told, and on to the next one, which must not wait for ever.
            Write-JuicerLog "La tarea $($next.Work) no se pudo empezar: $_"
            Show-JuicerGuiMessage "No se pudo empezar: $(([string]$next.Status).TrimEnd('…')).`n`nDetalle técnico: $_" 'Error' | Out-Null
            if ($next.Failed) { try { & $next.Failed } catch { Write-JuicerLog "No se pudo deshacer el estado de $($next.Work): $_" } }
        }
    }
}

# «Cancelar»: only for what reads, and never while it is changing something on its way (see
# Enter-JuicerGuiChange for the order these two are looked at).
function Stop-JuicerGuiTask {
    $t = $script:Gui.Task
    if (-not $t -or $t.Cancelled -or $t.Handle.IsCompleted -or $script:CancellableWork -notcontains $t.Work) { return }
    $script:Gui.Sync.Cancel = $true
    if ($script:Gui.Sync.Mutating) { $script:Gui.Sync.Cancel = $false; return }
    $t.Cancelled = $true
    [void]$t.PS.BeginStop($null, $null)
    Show-JuicerGuiProgress
    Set-JuicerGuiStatus 'Cancelando…'
}

# What is left after cancelling, in the status bar: only what is known for sure.
function Format-JuicerGuiCancelled {
    param([string]$Work, [bool]$Wrote)
    if ($script:MeasureWork -notcontains $Work) { return 'Cancelado.' }
    'Cancelado: no se ha guardado ninguna medida.' + $(if ($Wrote) { ' El frame pacer, que este juego no tenía, sí queda puesto (o se pondrá al cerrarlo): puedes quitarlo en su página.' } else { '' })
}

# What to tell when a work ends without a result: what the person was doing, in their words; the
# name of the work inside the program goes only to the log.
function Format-JuicerGuiFailure {
    param([string]$Status, [string]$Work, [hashtable]$Arguments, [string]$Detail)
    $what = $Status.TrimEnd('…', '.')
    $text = "No se pudo terminar: $what."
    if (Test-JuicerGuiMutating $Work $Arguments) { $text += "`n`nLo que ya se hubiera aplicado está en «Deshacer»." }
    "$text`n`nDetalle técnico: $Detail`n`nMás detalles en el archivo registro.log de Win Juicer: $(Get-JuicerLogPath)"
}

function Get-JuicerLogPath { Join-Path (Get-JuicerHome) 'registro.log' }

function Complete-JuicerGuiTask {
    $t = $script:Gui.Task
    Show-JuicerGuiProgress
    $live = $script:Gui.Sync.Status
    if ($live -and -not ($t -and $t.Cancelled)) { Set-JuicerGuiStatus ($live + (Format-JuicerGuiWaiting $script:Gui.Queue)) }
    Clear-JuicerGuiRunspaces
    # The next one is prepared once this one has loaded the module: not both at the same time.
    if ($script:Gui.Sync.Loaded -and -not $script:Gui.Spare -and -not $script:Gui.NoSpare -and -not $script:Gui.Closing) {
        try { $script:Gui.Spare = New-JuicerGuiSpare } catch { $script:Gui.NoSpare = $true; Write-JuicerLog "Sin sesión preparada para la próxima tarea: $_" }
    }
    if (-not $t -or -not $t.Handle.IsCompleted) { return }
    $script:Gui.Timer.Stop()
    $script:Gui.Task = $null
    $out = $null
    $err = $null
    try {
        $out = @($t.PS.EndInvoke($t.Handle))
        if ($t.PS.Streams.Error.Count -gt 0) { $err = $t.PS.Streams.Error[0] }
    } catch {
        $err = $_
    }
    $sync = $script:Gui.Sync
    if ($sync.Loaded) {
        $ended = if ($sync.Ended) { $sync.Ended } else { [DateTime]::UtcNow }
        Write-JuicerLog ('Tarea {0}: arranque {1:0} ms, trabajo {2:0} ms{3}' -f $t.Work, ($sync.Loaded - $t.Began).TotalMilliseconds, ($ended - $sync.Loaded).TotalMilliseconds, $(if ($t.Cancelled) { ' (cancelada)' } else { '' }))
    }
    # Nothing is running from here on, whatever it left on when it was cut.
    $sync.Mutating = $false
    $wrote = [bool]$sync.Wrote
    $t.PS.Dispose()
    Close-JuicerGuiRunspace $t.Runspace
    # Not what another one was doing: those texts end in «…».
    Set-JuicerGuiBusy $false $(if ($t.Before -and $t.Before -notmatch '…') { $t.Before } else { 'Listo.' })
    Show-JuicerGuiProgress
    $result = $null
    $warned = $null
    if ($out.Count -gt 0 -and $null -ne $out[-1]) { $result = $out[-1].psobject.BaseObject }
    if ($result -isnot [hashtable] -and $t.Cancelled) {
        if ($t.Failed) {
            try { & $t.Failed } catch { Write-JuicerLog "No se pudo deshacer el estado de $($t.Work): $_" }
        }
        Set-JuicerGuiStatus (Format-JuicerGuiCancelled $t.Work $wrote)
    } elseif ($result -isnot [hashtable]) {
        Write-JuicerLog "La tarea $($t.Work) falló: $err"
        Show-JuicerGuiMessage (Format-JuicerGuiFailure $t.Status $t.Work $t.Arguments "$err") 'Error' | Out-Null
        # Without Done the pending watch would stay stopped (Test-JuicerGuiPendingClosed stops it
        # before starting PacerPending), so a game waiting to be applied would never be retried.
        if ($t.Work -eq 'PacerPending') { Update-JuicerGuiPendingWatch (Get-JuicerGuiPending) }
        if ($t.Failed) {
            try { & $t.Failed } catch { Write-JuicerLog "No se pudo deshacer el estado de $($t.Work): $_" }
        }
        # A failed Run may have changed some things before failing: read the state again.
        if ($t.Work -eq 'Run') { Start-JuicerGuiSnapshotRefresh }
    } else {
        if ($err) {
            Write-JuicerLog "Aviso en $($t.Work): $err"
            # A change that finished with errors must not look clean: the first one goes to the status bar.
            if (Test-JuicerGuiMutating $t.Work $t.Arguments) {
                $first = if ($err.Exception) { $err.Exception.Message } else { [string]$err }
                $warned = "Hecho, con avisos: $first (más detalles en el archivo registro.log)"
            }
        }
        try {
            if ($t.Done) { & $t.Done $result }
        } catch {
            Write-JuicerLog "Error al mostrar $($t.Work): $_"
            Show-JuicerGuiMessage "Error al mostrar el resultado: $_" 'Error' | Out-Null
        }
        if ($warned) { Set-JuicerGuiStatus $warned }
    }
    Start-JuicerGuiNext
}

# --- Drawing ---------------------------------------------------------------------------

function Get-JuicerGuiTweakTip {
    param([hashtable]$Tweak)
    $s = $script:Gui.Snapshot.States[$Tweak.Id]
    $a = $script:Gui.Advice[$Tweak.Id]
    $rb = @{ No = 'efecto inmediato'; Explorador = 'reinicia el Explorador'; Sesion = 'al volver a iniciar sesión'; Reinicio = 'tras reiniciar' }[$Tweak.Reboot]
    $verdict = @{ Recomendado = 'Recomendado'; Opcional = 'Opcional'; NoRecomendado = 'No recomendado' }
    New-JuicerTip @(
        ('{0} · impacto {1} · {2}' -f $script:LevelNames[[int]$Tweak.Level], $Tweak.Impact.ToLowerInvariant(), $rb)
        "Qué hace: $($Tweak.What)"
        "Qué ganas: $($Tweak.Gain)"
        "Qué cuesta: $($Tweak.Cost)"
        $(if ($a) { "Para este equipo: $($verdict[$a.Verdict]). $($a.Reason)" })
        $(if ($s -and $s.Reason) { $s.Reason })
    )
}

# Undoable: Win Juicer put it like that. Said in words: a green mark alone does not tell it from the
# ones that were already right.
function Get-JuicerStateSuffix {
    param([string]$State, [bool]$Undoable)
    switch ($State) {
        'Aplicado' { return @($(if ($Undoable) { '  ✓ aplicado' } else { '  ✓ ya estaba así' }), '#4CC38A') }
        'Parcial' { return @('  ~ a medias', '#F5B400') }
        'NoAplica' { return @('  – no aplica', '#90909B') }
        'Error' { return @('  ! sin leer', '#FF8A80') }
    }
    @('', '#9A9AA5')
}

# Every colour of a text reaches 4.5:1 on the window's two backgrounds (tests/Ventana.Tests.ps1). The
# red of the borders (#E5484D) does not: for text, the light one.
$script:GuiLevelColors = @{ 0 = '#9A9AA5'; 1 = '#4CC38A'; 2 = '#4EA1FF'; 3 = '#FF8A80' }
$script:GuiSeverityColors = @{ Alto = '#FF8A80'; Medio = '#F5B400'; Bajo = '#4EA1FF'; Info = '#90909B'; Ok = '#4CC38A' }
$script:GuiAdviceColors = @{ Recomendado = '#4CC38A'; Opcional = '#F5B400'; NoRecomendado = '#FF8A80' }

# Where a tweak goes in its category: first what is left to do, and first of that what suits this PC.
function Get-JuicerTweakRank {
    param([string]$State, [string]$Verdict, [bool]$Undoable)
    if ($State -in 'Pendiente', 'Parcial') { return $(if ($Verdict -eq 'Recomendado') { 0 } else { 1 }) }
    if ($State -eq 'Error') { return 2 }
    if ($State -eq 'Aplicado') { return $(if ($Undoable) { 3 } else { 4 }) }
    5
}

# The categories of the list with their tweaks, in the order they are drawn: @{ Name; Tweaks }. The
# ones with something left to do come first; what ties keeps the catalog's order.
function Get-JuicerGuiTweakOrder {
    param([object[]]$Catalog, [hashtable]$States, [hashtable]$Advice)
    $groups = @(foreach ($cat in $script:CategoryOrder) {
            if ($cat -in 'Preferencias', 'Componentes', 'Apps') { continue }
            $n = 0
            $rows = @(foreach ($t in @($Catalog | Where-Object { $_.Category -eq $cat })) {
                    $s = $States[$t.Id]
                    $a = $Advice[$t.Id]
                    @{ Tweak = $t; At = $n; Rank = (Get-JuicerTweakRank $(if ($s) { $s.State } else { 'Pendiente' }) $(if ($a) { $a.Verdict } else { '' }) ([bool]($s -and $s.Undoable))) }
                    $n++
                })
            if ($rows.Count -eq 0) { continue }
            $rows = @($rows | Sort-Object { $_.Rank }, { $_.At })
            @{ Name = $cat; Tweaks = @($rows | ForEach-Object { $_.Tweak }); Todo = $rows[0].Rank -le 1 }
        })
    @($groups | Where-Object { $_.Todo })
    @($groups | Where-Object { -not $_.Todo })
}

# One tweak in the list: what it is and, at a glance, how far it goes (its
# level), whether it needs a restart and its state. The rest, in the details
# pane, which follows the mouse.
function New-JuicerTweakCheck {
    param([hashtable]$Tweak)
    $s = $script:Gui.Snapshot.States[$Tweak.Id]
    $a = $script:Gui.Advice[$Tweak.Id]
    $state = if ($s) { $s.State } else { 'Pendiente' }
    # One text that wraps as a whole: a long title or a narrow window moves
    # the marks to the next line instead of cutting them off.
    $row = New-JuicerUi TextBlock @{ TextWrapping = 'Wrap' }
    $add = {
        param([string]$Text, [string]$Color, [double]$Size)
        $run = New-Object System.Windows.Documents.Run $Text
        $run.Foreground = $Color
        if ($Size) { $run.FontSize = $Size }
        [void]$row.Inlines.Add($run)
    }
    # Only on what is left to do: on one that is already right it would ask for a click that does nothing.
    if ($a -and $a.Verdict -eq 'Recomendado' -and $state -in 'Pendiente', 'Parcial') { & $add '★ ' '#F5B400' 0 }
    # Nothing to do here (it was like that, or does not apply): the title steps back, and is still read.
    $settled = $state -eq 'NoAplica' -or ($state -eq 'Aplicado' -and -not $s.Undoable)
    & $add $Tweak.Title $(if ($settled) { '#9A9AA5' } elseif ($Tweak.Level -eq 3) { '#FF8A80' } else { '#E8E8E8' }) 0
    & $add ('  ' + $script:LevelNames[[int]$Tweak.Level].ToLowerInvariant()) $script:GuiLevelColors[[int]$Tweak.Level] 12
    if ($Tweak.Reboot -in 'Reinicio', 'Sesion') { & $add $(if ($Tweak.Reboot -eq 'Reinicio') { '  ↻ reinicio' } else { '  ↻ sesión' }) '#90909B' 12 }
    $suffix = Get-JuicerStateSuffix $state ([bool]($s -and $s.Undoable))
    if ($suffix[0]) { & $add $suffix[0] $suffix[1] 0 }
    $cb = New-JuicerUi CheckBox @{ Content = $row; Tag = $Tweak.Id; VerticalContentAlignment = 'Top' }
    if ($state -eq 'NoAplica') { $cb.IsEnabled = $false }
    $cb.Add_MouseEnter({ Show-JuicerGuiTweakDetail ([string]$this.Tag) -Hover })
    $cb.Add_GotKeyboardFocus({ Show-JuicerGuiTweakDetail ([string]$this.Tag) })
    $cb.Add_Click({ Show-JuicerGuiTweakDetail ([string]$this.Tag) -Focus; Update-JuicerGuiTweakCount })
    $script:Gui.Checks[$Tweak.Id] = $cb
    $cb
}

# A category's title with «todos» and «ninguno» for the ones shown in it.
function New-JuicerGuiCategoryHead {
    param([string]$Name)
    $dock = New-JuicerUi DockPanel @{ Margin = '0,12,0,4' }
    $both = New-JuicerUi StackPanel @{ Orientation = 'Horizontal'; Margin = '0,0,-6,0' }
    ('System.Windows.Controls.DockPanel' -as [type])::SetDock($both, 'Right')
    foreach ($label in 'todos', 'ninguno') {
        $b = New-JuicerUi Button @{ Content = $label; Tag = @{ Category = $Name; On = ($label -eq 'todos') }; Padding = '7,1'; Margin = '0,0,6,0'; FontSize = 12; ToolTip = $(if ($label -eq 'todos') { 'Marca los que se ven de esta categoría y se pueden aplicar' } else { 'Desmarca los de esta categoría' }) }
        # «todos» alone does not say of what.
        Set-JuicerUiName $b "$(if ($label -eq 'todos') { 'Marcar todos' } else { 'Desmarcar todos' }): $Name"
        $b.Add_Click({ Set-JuicerGuiCategoryChecks $this.Tag.Category ([bool]$this.Tag.On) })
        [void]$both.Children.Add($b)
    }
    [void]$dock.Children.Add($both)
    [void]$dock.Children.Add((New-JuicerUi TextBlock @{ Text = $Name; Foreground = '#F5B400'; FontWeight = 'SemiBold'; FontSize = 14; VerticalAlignment = 'Center' }))
    $dock
}

function Show-JuicerGuiTweaks {
    $c = $script:Gui.C
    $checked = @($script:Gui.Checks.Keys | Where-Object { $script:Gui.Checks[$_].IsChecked })
    $script:Gui.Checks = @{}
    $script:Gui.TweakGroups = New-Object System.Collections.ArrayList
    $c.TweakList.Children.Clear()
    # One column: one line per tweak, read top to bottom, with what is left to do first.
    foreach ($group in @(Get-JuicerGuiTweakOrder @(Get-JuicerCatalog) $script:Gui.Snapshot.States $script:Gui.Advice)) {
        $head = New-JuicerGuiCategoryHead $group.Name
        [void]$c.TweakList.Children.Add($head)
        $boxes = @()
        foreach ($t in $group.Tweaks) {
            $cb = New-JuicerTweakCheck $t
            $s = $script:Gui.Snapshot.States[$t.Id]
            if ($checked -contains $t.Id -and $cb.IsEnabled -and $s -and $s.State -in 'Pendiente', 'Parcial') { $cb.IsChecked = $true }
            [void]$c.TweakList.Children.Add($cb)
            $boxes += @{ Check = $cb; Tweak = $t }
        }
        [void]$script:Gui.TweakGroups.Add(@{ Name = $group.Name; Head = $head; Items = $boxes })
    }
    Show-JuicerGuiToggleLists
    Show-JuicerGuiPowerAndDns
    Show-JuicerGuiTweakTotals
    Set-JuicerGuiTweakFilter
    # What the pane says of the one on it has changed with the rest.
    Update-JuicerGuiTweakDetail
}

# How many there are of each in «Mostrar», whatever is typed in the search box.
function Show-JuicerGuiTweakTotals {
    foreach ($it in $script:Gui.C.TweakShow.Items) {
        $show = [string]$it.Tag
        # That one changes with every click, and the line under the list says it.
        if ($show -eq 'Marcado') { continue }
        $n = 0
        foreach ($g in @($script:Gui.TweakGroups)) {
            foreach ($e in $g.Items) {
                $s = $script:Gui.Snapshot.States[$e.Tweak.Id]
                $a = $script:Gui.Advice[$e.Tweak.Id]
                if (Test-JuicerTweakFilter $e.Tweak '' '' $show $(if ($s) { $s.State } else { 'Pendiente' }) $(if ($a) { $a.Verdict } else { '' }) $false) { $n++ }
            }
        }
        $it.Content = (([string]$it.Content) -replace ' \(\d+\)$') + " ($n)"
    }
}

# Whether a tweak passes the filters: a search in its title, what it does
# and its id; its level; and its state, the advice or being checked.
function Test-JuicerTweakFilter {
    param([hashtable]$Tweak, [string]$Query, [string]$Level, [string]$Show, [string]$State, [string]$Verdict, [bool]$Checked)
    if ($Query -and -not ((Test-JuicerContains $Tweak.Title $Query) -or (Test-JuicerContains $Tweak.What $Query) -or (Test-JuicerContains $Tweak.Id $Query))) { return $false }
    if ($Level -and [string]$Tweak.Level -ne $Level) { return $false }
    switch ($Show) {
        'Pendiente' { return $State -in 'Pendiente', 'Parcial' }
        'Aplicado' { return $State -eq 'Aplicado' }
        'Recomendado' { return $Verdict -eq 'Recomendado' }
        'Marcado' { return $Checked }
    }
    $true
}

function Set-JuicerGuiTweakFilter {
    $c = $script:Gui.C
    $q = ([string]$c.TweakSearch.Text).Trim()
    $level = if ($c.TweakLevel.SelectedItem) { [string]$c.TweakLevel.SelectedItem.Tag } else { '' }
    $show = if ($c.TweakShow.SelectedItem) { [string]$c.TweakShow.SelectedItem.Tag } else { '' }
    $shown = 0
    # The ones that «Mostrar» alone leaves out: with nothing in sight, that is said.
    $hidden = 0
    foreach ($g in @($script:Gui.TweakGroups)) {
        $any = $false
        foreach ($e in $g.Items) {
            $s = $script:Gui.Snapshot.States[$e.Tweak.Id]
            $a = $script:Gui.Advice[$e.Tweak.Id]
            $ok = Test-JuicerTweakFilter $e.Tweak $q $level $show $(if ($s) { $s.State } else { 'Pendiente' }) $(if ($a) { $a.Verdict } else { '' }) ([bool]$e.Check.IsChecked)
            $e.Check.Visibility = $(if ($ok) { 'Visible' } else { 'Collapsed' })
            if ($ok) { $any = $true; $shown++ }
            elseif ($show -and $shown -eq 0 -and (Test-JuicerTweakFilter $e.Tweak $q $level '' '' '' $false)) { $hidden++ }
        }
        $g.Head.Visibility = $(if ($any) { 'Visible' } else { 'Collapsed' })
    }
    $none = $shown -eq 0 -and @($script:Gui.TweakGroups).Count -gt 0
    $c.TweakNone.Text = $(if ($none) { Format-JuicerGuiNoTweaks $show ([bool]($q -or $level)) $hidden } else { '' })
    $c.TweakNone.Visibility = $(if ($none) { 'Visible' } else { 'Collapsed' })
    Update-JuicerGuiTweakCount
}

# An empty list says why, and where the rest are. Filtered: something is typed in the search box, or a
# level chosen. Hidden: how many would be seen with «Mostrar: Todos».
function Format-JuicerGuiNoTweaks {
    param([string]$Show, [bool]$Filtered, [int]$Hidden)
    $rest = if ($Hidden -gt 0) { " Con «Todos» en «Mostrar» $(if ($Hidden -eq 1) { 'sale 1' } else { "salen $Hidden" })." } else { '' }
    if ($Show -eq 'Marcado') { return "No hay ninguno seleccionado$(if ($Filtered) { ' que coincida' }).$rest" }
    if ($Show -eq 'Pendiente' -and -not $Filtered) { return "No queda nada por aplicar en este equipo.$rest" }
    if ($Show -eq 'Pendiente') { return "Nada de lo que queda por aplicar coincide.$rest" }
    "Ningún ajuste coincide.$rest"
}

# What is checked and can be applied or undone, shown or hidden by a filter:
# a filter changes what is seen, not what was chosen.
function Get-JuicerGuiCheckedTweaks {
    @(foreach ($k in $script:Gui.Checks.Keys) {
            $cb = $script:Gui.Checks[$k]
            if ($cb.IsChecked -and $cb.IsEnabled) { $k }
        })
}

function Update-JuicerGuiTweakCount {
    $c = $script:Gui.C
    $n = @(Get-JuicerGuiCheckedTweaks).Count
    $total = $script:Gui.Checks.Count
    $shown = @($script:Gui.Checks.Values | Where-Object { $_.Visibility -eq 'Visible' }).Count
    $c.TweakCount.Text = '{0} · {1} de {2} a la vista' -f (Format-JuicerCount $n 'seleccionado'), $shown, $total
    $c.BtnApply.Content = $(if ($n -gt 0) { "Aplicar seleccionados ($n)" } else { 'Aplicar seleccionados' })
}

function Set-JuicerGuiCategoryChecks {
    param([string]$Category, [bool]$On)
    $g = @($script:Gui.TweakGroups | Where-Object { $_.Name -eq $Category }) | Select-Object -First 1
    if (-not $g) { return }
    foreach ($e in $g.Items) {
        if (-not $e.Check.IsEnabled) { continue }
        if (-not $On) { $e.Check.IsChecked = $false; continue }
        $s = $script:Gui.Snapshot.States[$e.Tweak.Id]
        if ($e.Check.Visibility -eq 'Visible' -and $s -and $s.State -in 'Pendiente', 'Parcial') { $e.Check.IsChecked = $true }
    }
    Update-JuicerGuiTweakCount
}

# Whether the pane stays on the tweak that was clicked whatever row the mouse crosses, on its way to
# the pane itself to begin with.
function Set-JuicerGuiDetailPin {
    param([bool]$On)
    $script:Gui.DetailPinned = $On
    $script:Gui.C.DetailPin.Visibility = $(if ($On) { 'Visible' } else { 'Collapsed' })
}

# The same tweak, written again: its state or what it changes is not what it was.
function Update-JuicerGuiTweakDetail {
    $keep = [string]$script:Gui.DetailId
    if (-not $keep) { return }
    $script:Gui.DetailId = $null
    Show-JuicerGuiTweakDetail $keep
}

# Everything about one tweak, for someone deciding whether they want it.
# Hover (the mouse over a row) only fills it in, and not while a tweak is pinned; Focus (a click) pins
# it and also brings its tab to the front, so moving the mouse never takes the preferences away from
# under it. Reaching a row with the keyboard fills it in too.
function Show-JuicerGuiTweakDetail {
    param([string]$Id, [switch]$Focus, [switch]$Hover)
    if ($Hover -and $script:Gui.DetailPinned) { return }
    if ($Focus) {
        $script:Gui.C.SideTabs.SelectedItem = $script:Gui.C.TabSideDetail
        Set-JuicerGuiDetailPin $true
    }
    if ($script:Gui.DetailId -eq $Id) { return }
    $t = Find-JuicerTweak $Id
    if (-not $t) { return }
    $script:Gui.DetailId = $Id
    $p = $script:Gui.C.TweakDetail
    $p.Children.Clear()
    $s = $script:Gui.Snapshot.States[$Id]
    $a = $script:Gui.Advice[$Id]
    $state = if ($s) { $s.State } else { 'Pendiente' }
    $add = {
        param([string]$Text, [string]$Color = '#C8C8D0', [string]$Weight = 'Normal', [double]$Size = 13, [string]$Margin = '0,2,0,0')
        [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = $Text; Foreground = $Color; FontWeight = $Weight; FontSize = $Size; TextWrapping = 'Wrap'; Margin = $Margin }))
    }
    & $add $t.Title '#E8E8E8' 'SemiBold' 16 '0,0,0,2'
    $rb = @{ No = 'efecto inmediato'; Explorador = 'reinicia el Explorador'; Sesion = 'al volver a iniciar sesión'; Reinicio = 'tras reiniciar' }[$t.Reboot]
    & $add ('{0} · impacto {1} · {2}' -f $script:LevelNames[[int]$t.Level], ([string]$t.Impact).ToLowerInvariant(), $rb) $script:GuiLevelColors[[int]$t.Level] 'Normal' 12
    $stateText = switch ($state) {
        'Aplicado' { if ($s.Undoable) { '✓ Aplicado por Win Juicer: se puede deshacer.' } else { '✓ Ya estaba así en este equipo.' } }
        'Parcial' { '~ A medias: algo de lo que cambia ya está y algo no.' }
        'NoAplica' { '– No aplica en este equipo.' }
        'Error' { '! No se pudo leer su estado.' }
        default { 'Sin aplicar.' }
    }
    if ($s -and $s.Reason) { $stateText += " $($s.Reason)" }
    & $add $stateText $(if ($state -eq 'Aplicado') { '#4CC38A' } else { '#9A9AA5' }) 'Normal' 12 '0,6,0,0'
    if ($a) {
        $verdict = @{ Recomendado = 'Recomendado'; Opcional = 'Opcional'; NoRecomendado = 'No recomendado' }[$a.Verdict]
        & $add "Para este equipo: $verdict. $($a.Reason)" $script:GuiAdviceColors[$a.Verdict] 'Normal' 12 '0,4,0,0'
    }
    foreach ($sec in @(@('Qué hace', $t.What), @('Qué ganas', $t.Gain), @('Qué cuesta', $t.Cost))) {
        & $add $sec[0] '#F5B400' 'SemiBold' 13 '0,10,0,0'
        & $add $sec[1]
    }
    & $add 'Qué cambia exactamente' '#F5B400' 'SemiBold' 13 '0,10,0,0'
    # Without the filter, what is not there yet would count as one empty line.
    $lines = @($script:Gui.Snapshot.Changes[$Id] | Where-Object { $_ })
    if ($lines.Count -eq 0) { $lines = @($(if ($script:Gui.ChangesPending) { '(calculando…)' } else { '(nada en este equipo)' })) }
    $box = New-JuicerUi TextBlock @{ Text = (($lines | ForEach-Object { '· ' + $_ }) -join "`n"); FontFamily = 'Consolas'; FontSize = 12; Foreground = '#C8C8D0'; TextWrapping = 'Wrap'; Margin = '0,2,0,0' }
    [void]$p.Children.Add($box)
    & $add "Se deshace en Deshacer, o desde la línea de órdenes con -Deshacer $Id. Para aplicarlo así: -Aplicar $Id." '#90909B' 'Normal' 12 '0,10,0,0'
}

# The two lists of switches.
function Show-JuicerGuiToggleLists {
    Show-JuicerGuiToggles 'Preferencias' $script:Gui.C.PrefPanel
    Show-JuicerGuiToggles 'Componentes' $script:Gui.C.CompPanel
}

# Preferences and components: checked means on, and a click applies.
function Show-JuicerGuiToggles {
    param([string]$Category, $Panel)
    $Panel.Children.Clear()
    $waiting = Get-JuicerGuiQueuedToggles $script:Gui.Queue
    foreach ($t in @(Get-JuicerCatalog | Where-Object { $_.Category -eq $Category })) {
        $s = $script:Gui.Snapshot.States[$t.Id]
        $cb = New-JuicerUi CheckBox @{ Content = (New-JuicerUi TextBlock @{ Text = $t.Title; TextWrapping = 'Wrap' }); Tag = $t.Id; ToolTip = (Get-JuicerGuiTweakTip $t); Style = $script:Gui.Window.FindResource('Switch') }
        Set-JuicerUiName $cb $t.Title
        $cb.IsChecked = $(if ($waiting.ContainsKey($t.Id)) { $waiting[$t.Id] } else { [bool]($s -and $s.State -eq 'Aplicado') })
        if (-not $s -or $s.State -in 'NoAplica', 'Error') { $cb.IsEnabled = $false }
        $cb.Add_Click({ Invoke-JuicerGuiToggle ([string]$this.Tag) ([bool]$this.IsChecked) })
        [void]$Panel.Children.Add($cb)
    }
}

# What turning on something with Ask (src/Catalog.ps1) says first: what it is and what it costs.
function Format-JuicerGuiCostConfirm {
    param([hashtable]$Tweak)
    "$($Tweak.Title)`n`n$($Tweak.What)`n`n$($Tweak.Cost)$(if ($Tweak.Reboot -eq 'Reinicio') { ' Queda activo al reiniciar.' })`n`n¿Activarlo?"
}

# A click on one of them: a task of its own, or one more in the one that is waiting.
function Invoke-JuicerGuiToggle {
    param([string]$Id, [bool]$On)
    $t = $(if ($On) { Find-JuicerTweak $Id })
    if ($t -and $t.Ask -and -not (Confirm-JuicerGui (Format-JuicerGuiCostConfirm $t) 'Warning' -YesText 'Activar')) {
        # Back as it was: the click has already moved it.
        foreach ($p in $script:Gui.C.PrefPanel, $script:Gui.C.CompPanel) {
            foreach ($cb in $p.Children) { if ([string]$cb.Tag -eq $Id) { $cb.IsChecked = $false } }
        }
        return
    }
    if (Add-JuicerGuiToggle $script:Gui.Queue $Id $On) {
        Set-JuicerGuiStatus 'Aplicando… (espera a que acabe lo que está en marcha)'
        return
    }
    # Failed: a switch must not stay as it was clicked.
    Start-JuicerGuiTask 'Aplicando…' 'Run' @{ Toggles = @(@{ Id = $Id; On = $On }) } { param($r) Complete-JuicerGuiRun $r } -Key 'preferencias' -Failed { Show-JuicerGuiToggleLists }
}

function Show-JuicerGuiPowerAndDns {
    $c = $script:Gui.C
    $plan = $script:Gui.Snapshot.States['energia.plan']
    $mode = $script:Gui.Snapshot.States['energia.modo']
    $planOk = $plan -and $plan.State -ne 'NoAplica'
    $modeOk = $mode -and $mode.State -ne 'NoAplica'
    $a = $script:Gui.Advice['energia.plan']
    $am = $script:Gui.Advice['energia.modo']
    # On a laptop the advisor recommends the power mode and not the plan (battery, heat): the buttons follow it.
    $preferMode = $modeOk -and $am -and $am.Verdict -eq 'Recomendado' -and $a -and $a.Verdict -eq 'NoRecomendado'
    $script:Gui.PlanId = if ($planOk -and -not $preferMode) { 'energia.plan' } elseif ($modeOk) { 'energia.modo' } else { $null }
    $note = switch ($script:Gui.PlanId) {
        'energia.plan' { 'Plan «Win Juicer»: Máximo rendimiento, sin aparcar núcleos ni ahorro en PCIe, USB ni disco. ' + $(if ($plan.State -eq 'Aplicado') { 'Activo.' } else { 'No activo.' }) }
        'energia.modo' { '«Modo de energía: mejor rendimiento», el control del icono de la batería, para la fuente que uses ahora: aplícalo con el cargador conectado. ' + $(if ($mode.State -eq 'Aplicado') { 'Activo.' } else { 'No activo.' }) }
        default { if ($plan -and $plan.Reason) { $plan.Reason } else { 'No disponible en este equipo.' } }
    }
    if ($script:Gui.PlanId -eq 'energia.plan' -and $a -and $a.Verdict -eq 'NoRecomendado') { $note += " $($a.Reason)" }
    if ($script:Gui.PlanId -eq 'energia.modo' -and $am) { $note += " $($am.Reason)" }
    $c.PlanNote.Text = $note
    $c.BtnPlanAdd.Visibility = $(if ($script:Gui.PlanId) { 'Visible' } else { 'Collapsed' })
    $c.BtnPlanRemove.Visibility = $c.BtnPlanAdd.Visibility

    $c.DnsCombo.Items.Clear()
    $providers = Get-JuicerDnsProviders
    foreach ($k in $providers.Keys) { [void]$c.DnsCombo.Items.Add((New-JuicerUi ComboBoxItem @{ Content = $providers[$k].Title; Tag = $k; ToolTip = $providers[$k].What })) }
    $dns = @($script:Gui.Snapshot.Dns)
    if ($dns.Count -eq 0) {
        $c.DnsNote.Text = 'No hay ningún adaptador de red físico conectado.'
    } else {
        $c.DnsNote.Text = (@($dns | ForEach-Object {
                    $what = if ($_.Provider -ne 'Otro') { $providers[$_.Provider].Title } else { (@($_.V4) + @($_.V6)) -join ', ' }
                    "$($_.Adapter): $what"
                }) -join "`n") + "`nNo baja el ping: sirve para filtrar malware, anuncios o webs para adultos, o si el de tu operador falla."
        $first = $dns[0].Provider
        for ($i = 0; $i -lt $c.DnsCombo.Items.Count; $i++) { if ($c.DnsCombo.Items[$i].Tag -eq $first) { $c.DnsCombo.SelectedIndex = $i } }
    }
    $c.BtnDnsUndo.Visibility = $(if (Get-JuicerJournalEntry (Read-JuicerJournalSafe) 'red.dns') { 'Visible' } else { 'Collapsed' })
    # With the content protection on, the DNS is its and stays put.
    $shield = $script:Gui.Shield
    $locked = [bool]($shield -and $shield.Active)
    $c.DnsCombo.IsEnabled = -not $locked
    Set-JuicerGuiButton 'BtnDns' (-not $locked)
    if ($locked) {
        $c.BtnDnsUndo.Visibility = 'Collapsed'
        $c.DnsNote.Text = "Lo fija la protección contra contenido adulto ($($shield.ProviderTitle)): no se puede cambiar."
    }
}

# The card on Empezar: the two levels while it is off; once on, what it does,
# at which level and since when, the way up to estricta, and the sites it
# blocks for good. Nothing that turns it off.
function Show-JuicerGuiShield {
    param([hashtable]$Info)
    $c = $script:Gui.C
    $script:Gui.Shield = $Info
    $on = [bool]($Info -and $Info.Active)
    $c.ShieldOffPanel.Visibility = $(if ($on) { 'Collapsed' } else { 'Visible' })
    $c.ShieldOnPanel.Visibility = $(if ($on) { 'Visible' } else { 'Collapsed' })
    if (-not $on) {
        $c.ShieldTitle.Text = 'Protección contra contenido adulto'
        $c.ShieldNote.Text = 'Bloquea el porno en todo el equipo, en cualquier navegador, app o juego, y cierra los atajos para saltárselo. La estricta, la recomendada si es para dejarlo, también cierra proxies, VPN y Reddit y quita las ventanas privadas. Opcional, y para siempre: una vez activada no se puede desactivar.'
        return
    }
    $since = ''
    try { $since = ' desde el ' + ([datetime]$Info.Since).ToString('d') } catch { Write-Verbose "Fecha ilegible: $($Info.Since)" }
    $strict = [int]$Info.Level -ge 2
    $c.ShieldTitle.Text = "✓ Protección contra contenido adulto: activa, $(([string]$Info.LevelTitle).ToLowerInvariant())"
    $what = if ($strict) { 'Bloquea las webs para adultos, proxies y VPN en todo el equipo, el DNS sólo va al filtro, la búsqueda segura y YouTube estricto son obligatorios, y Chrome, Edge, Brave y Firefox no tienen ventanas privadas.' } else { 'Bloquea las webs para adultos en todo el equipo, cierra los atajos más comunes y obliga a la búsqueda segura. La estricta, además, cierra proxies, VPN y Reddit y quita las ventanas privadas.' }
    $note = "Activa$since, con $($Info.ProviderTitle). $what Es para siempre: no se puede desactivar ni bajar de nivel."
    if ($Info.Firewall -eq 'Otro') { $note += ' El cortafuegos lo lleva otro programa: los bloqueos del de Windows no se aplican, el filtro sí.' }
    if ($Info.Phone) { $note += " En el móvil (Android: Ajustes, Red, DNS privado): $($Info.Phone)." }
    $c.ShieldNote.Text = $note
    $c.BtnShieldUp.Visibility = $(if ($strict) { 'Collapsed' } else { 'Visible' })
    $presets = @(if ($Info.Blocked) { $Info.Blocked.Presets })
    foreach ($k in 'X', 'Reddit', 'Tumblr') {
        $done = $presets -contains $k
        $t = $script:ShieldPresets[$k].Title
        $c["BtnShield$k"].Content = $(if ($done) { "✓ $t bloqueado" } else { "Bloquear $t…" })
        Set-JuicerGuiButton "BtnShield$k" (-not $done)
    }
    $list = @(Format-JuicerShieldBlocked $Info.Blocked)
    $c.ShieldBlocked.Text = $(if ($list.Count -gt 0) { 'Bloqueadas para siempre: ' + ($list -join ', ') + '.' } else { 'Puedes bloquear para siempre las webs que quieras, además de las de adultos: no se podrán desbloquear.' })
}

function Complete-JuicerGuiShieldTask {
    param($R, [string]$Done)
    Show-JuicerGuiShield $R.Info
    Show-JuicerGuiPowerAndDns
    # The browsers' rules and the firewall's, counted: a first start puts
    # some thirty, too many lines for a message.
    $all = @($R.Fixed)
    $browser = @($all | Where-Object { $_ -match '^(Chrome|Edge|Brave|Firefox):' })
    $fw = @($all | Where-Object { $_ -like 'Cortafuegos:*' })
    $lines = @($all | Where-Object { $browser -notcontains $_ -and ($fw.Count -lt 3 -or $fw -notcontains $_) } | ForEach-Object { "✓ $_" })
    # Only the strict level leaves no other DNS; the other one closes the public ones that do not filter.
    $closed = $(if ([int]$R.Info.Level -ge 2) { 'el DNS no puede salir del filtro, ni cifrado' } else { 'los DNS públicos sin filtro no responden, ni cifrados' })
    if ($fw.Count -ge 3) { $lines += "✓ Cortafuegos: $($fw.Count) reglas ($closed)" }
    if ($browser.Count -gt 3) { $lines += "✓ Navegadores: $($browser.Count) reglas en Chrome, Edge, Brave y Firefox (búsqueda segura, YouTube restringido, sin DNS cifrado propio$(if ([int]$R.Info.Level -ge 2) { ', sin ventanas privadas ni proxy' }))" }
    elseif ($browser.Count -gt 0) { $lines += @($browser | ForEach-Object { "✓ $_" }) }
    $text = if ($lines.Count -gt 0) { "${Done}:`n`n" + ($lines -join "`n") + "`n`nCierra del todo los navegadores abiertos (Brave, Chrome y Edge siguen en segundo plano al cerrar la ventana: icono junto al reloj, «Salir»), o reinicia el PC. Después pulsa «Comprobar que funciona»." } else { $Done + '.' }
    Show-JuicerGuiMessage $text | Out-Null
    Set-JuicerGuiStatus "$Done."
}

# The check, as a message: each point with ✓, ✗ or ?, and why. That it works is only said when the
# real test has been answered; without an answer, that it could not be checked.
function Invoke-JuicerGuiShieldCheck {
    Start-JuicerGuiTask 'Comprobando que la protección funciona…' 'ShieldCheck' @{} -First -Quiet {
        param($r)
        $lines = foreach ($x in @($r.Checks)) {
            $m = if ($x.Ok -eq $true) { '✓' } elseif ($x.Ok -eq $false) { '✗' } else { '?' }
            "$m $($x.Title)$(if ($x.Detail) { "`n    $($x.Detail)" })"
        }
        $v = Get-JuicerShieldVerdict @($r.Checks)
        Show-JuicerGuiMessage ((@($v.Title) + @($lines) + @($v.End)) -join "`n`n") $(if ($v.Ok -eq $true) { 'Information' } else { 'Warning' }) | Out-Null
        Set-JuicerGuiStatus "$($v.Title)."
    }
}

# Two questions, the second a warning: there is no way back from Win Juicer.
function Invoke-JuicerGuiShieldOn {
    param([int]$Level = 2)
    if ($script:Gui.Shield -and $script:Gui.Shield.Active) { return }
    $text = (@('Protección contra contenido adulto') + @(Get-JuicerShieldExplanation $Level) + @('¿Activarla?')) -join "`n`n"
    if (-not (Confirm-JuicerGui $text -YesText 'Activar…')) { return }
    $name = $script:ShieldLevels[$Level].Title.ToLowerInvariant()
    if (-not (Confirm-JuicerGui "Última confirmación: después no se puede desactivar desde Win Juicer, ni con «Deshacer todo», ni bajar de nivel. ¿Activar la protección contra contenido adulto, $name, para siempre en este equipo?" 'Warning' -YesText 'Activar para siempre')) { return }
    Start-JuicerGuiTask 'Activando la protección contra contenido adulto…' 'Shield' @{ Level = $Level } {
        param($r)
        Complete-JuicerGuiShieldTask $r 'Protección activada'
    }
}

function Invoke-JuicerGuiShieldUp {
    if (-not ($script:Gui.Shield -and $script:Gui.Shield.Active) -or [int]$script:Gui.Shield.Level -ge 2) { return }
    $text = (@('Pasar a la estricta') + @(Get-JuicerShieldExplanation 2) + @('¿Pasar a la estricta?')) -join "`n`n"
    if (-not (Confirm-JuicerGui $text -YesText 'Pasar a la estricta…')) { return }
    if (-not (Confirm-JuicerGui 'Última confirmación: después no se puede volver a la equilibrada. ¿Pasar a la estricta para siempre?' 'Warning' -YesText 'Pasar para siempre')) { return }
    Start-JuicerGuiTask 'Pasando la protección a la estricta…' 'Shield' @{ Level = 2 } {
        param($r)
        Complete-JuicerGuiShieldTask $r 'Protección estricta'
    }
}

# A site, X, Reddit or Tumblr, for good, after one question that says so.
function Invoke-JuicerGuiShieldBlock {
    param([string]$Site)
    if (-not ($script:Gui.Shield -and $script:Gui.Shield.Active)) { return }
    $Site = ([string]$Site).Trim()
    if (-not $Site) { Show-JuicerGuiMessage 'Escribe la web que quieres bloquear, como ejemplo.com.' | Out-Null; return }
    $preset = @($script:ShieldPresets.Keys | Where-Object { $_ -eq $Site })
    if ($preset.Count -gt 0) {
        $what = $script:ShieldPresets[$preset[0]].Title
    } else {
        $names = @(ConvertTo-JuicerBlockHosts $Site)
        if ($names.Count -eq 0) { Show-JuicerGuiMessage "«$Site» no parece una web. Escríbela como ejemplo.com." 'Warning' | Out-Null; return }
        $what = $names[0]
    }
    # Which names it blocks, and that the site's other addresses are not among them.
    $notice = Get-JuicerShieldBlockNotice @($Site)
    if (-not (Confirm-JuicerGui "¿Bloquear $what en todo el equipo, para siempre? No se podrá desbloquear desde Win Juicer.$(if ($notice) { "`n`n$notice" })" 'Warning' -YesText 'Bloquear para siempre')) { return }
    Start-JuicerGuiTask "Bloqueando $what…" 'Shield' @{ Block = @($Site) } {
        param($r)
        Show-JuicerGuiShield $r.Info
        $script:Gui.C.ShieldWeb.Text = ''
        Set-JuicerGuiStatus $(if (@($r.Added).Count -gt 0) { 'Bloqueada para siempre.' } else { 'Ya estaba bloqueada.' })
    }
}

# The frame times of a measurement: a line, the target as a dashed line,
# and the top of the scale. Points and dashes are built as numbers, never
# parsed from text, so a comma decimal separator cannot break them.
function New-JuicerFrameChart {
    param([hashtable]$Chart, [double]$Width = 560, [double]$Height = 110)
    $series = @($Chart.Series)
    $target = [double]$Chart.TargetMs
    $top = [Math]::Max([double]$Chart.MaxMs, 1.5 * $target)
    if ($top -le 0) { $top = 1 }
    $canvas = New-JuicerUi Canvas @{ Width = $Width; Height = $Height; Background = '#17171C'; Margin = '0,6,0,2'; HorizontalAlignment = 'Left'; ClipToBounds = $true }
    $points = New-Object System.Windows.Media.PointCollection
    $last = [Math]::Max(1, $series.Count - 1)
    for ($i = 0; $i -lt $series.Count; $i++) {
        $points.Add((New-Object System.Windows.Point ($Width * $i / $last), ($Height - $Height * [double]$series[$i] / $top)))
    }
    $line = New-Object System.Windows.Shapes.Polyline
    $line.Points = $points
    $line.Stroke = ('System.Windows.Media.Brushes' -as [type])::DeepSkyBlue
    $line.StrokeThickness = 1.3
    [void]$canvas.Children.Add($line)
    if ($target -gt 0) {
        $y = $Height - $Height * $target / $top
        $mark = New-Object System.Windows.Shapes.Line
        $mark.X1 = 0; $mark.X2 = $Width; $mark.Y1 = $y; $mark.Y2 = $y
        $mark.Stroke = ('System.Windows.Media.Brushes' -as [type])::MediumSeaGreen
        $mark.StrokeThickness = 1
        $dash = New-Object System.Windows.Media.DoubleCollection
        $dash.Add(4); $dash.Add(3)
        $mark.StrokeDashArray = $dash
        [void]$canvas.Children.Add($mark)
        $label = New-JuicerUi TextBlock @{ Text = ('{0:N2} ms' -f $target); Foreground = '#4CC38A'; FontSize = 11 }
        ('System.Windows.Controls.Canvas' -as [type])::SetLeft($label, 4)
        ('System.Windows.Controls.Canvas' -as [type])::SetTop($label, [Math]::Max(0, $y - 14))
        [void]$canvas.Children.Add($label)
    }
    $topLabel = New-JuicerUi TextBlock @{ Text = ('{0:N1} ms' -f $top); Foreground = '#90909B'; FontSize = 11 }
    ('System.Windows.Controls.Canvas' -as [type])::SetRight($topLabel, 4)
    [void]$canvas.Children.Add($topLabel)
    $canvas
}

# --- How a game has gone ----------------------------------------------------------------

# When a measurement was made, or $null if it cannot be read: it is text in Windows PowerShell and a date in PowerShell 7.
function Get-JuicerTrendDate {
    param($Value)
    if ($null -eq $Value) { return $null }
    try { [datetime]$Value } catch { $null }
}

# A scale of three or four round values that holds all of these. It does not start at zero, where every
# game would be a flat line at the top, but it covers 20 FPS at least: a difference of 2 must not look like a fall.
function Get-JuicerTrendScale {
    param([double[]]$Values)
    $m = $Values | Measure-Object -Minimum -Maximum
    $low = [double]$m.Minimum
    $high = [double]$m.Maximum
    if ($high - $low -lt 20) {
        $low = [Math]::Max(0, ($low + $high) / 2 - 10)
        $high = $low + 20
    }
    foreach ($step in 10, 20, 50, 100, 200, 500, 1000, 2000, 5000) {
        $from = [Math]::Floor($low / $step) * $step
        $to = [Math]::Ceiling($high / $step) * $step
        if (($to - $from) / $step -le 3) { break }
    }
    @{ Low = $from; High = $to; Ticks = @(for ($v = $from; $v -le $to; $v += $step) { $v }) }
}

# Where everything goes in a chart of that size. Only numbers, so it is tested without drawing. One
# measurement after another, evenly apart: by their dates, the three of one evening would be one on top of the other.
# @{ Left; Right; Top; Bottom (the plot); Ticks = @(@{ Y; Text }); Columns = @(@{ X; Avg; Low1; Comparable; Driver }) },
# where Avg and Low1 are heights (Low1 $null when it was not measured) and Driver what to write there, or ''.
function Get-JuicerTrendLayout {
    param([Parameter(Mandatory)][object[]]$Points, [double]$Width, [double]$Height)
    $left = 34; $right = $Width - 8; $top = 20; $bottom = $Height - 22
    $values = @(foreach ($p in $Points) { foreach ($v in $p.AvgFps, $p.Low1) { if ([double]$v -gt 0) { [double]$v } } })
    $scale = Get-JuicerTrendScale $values
    $toY = { param($Value) $bottom - ($bottom - $top) * ([double]$Value - $scale.Low) / ($scale.High - $scale.Low) }
    # The first and the last one a little inside, so their marks are not over the axis nor cut.
    $gap = ($right - $left - 24) / [Math]::Max(1, $Points.Count - 1)
    $free = 0
    $columns = @(for ($i = 0; $i -lt $Points.Count; $i++) {
            $p = $Points[$i]
            $x = $left + 12 + $gap * $i
            $label = ''
            if ($p.DriverChanged) {
                # Two changes together: the second keeps its line, and its name is in the text below.
                $label = "Driver $($p.Driver)"
                $wide = 6.6 * $label.Length
                $at = $(if ($x + 5 + $wide -le $right) { $x + 5 } else { $x - 5 - $wide })
                if ($at -lt $free) { $label = '' } else { $free = $at + $wide + 8 }
            }
            @{
                X = $x; Avg = (& $toY $p.AvgFps); Low1 = $(if ([double]$p.Low1 -gt 0) { & $toY $p.Low1 } else { $null })
                Comparable = [bool]$p.Comparable; Changed = [bool]$p.DriverChanged; Driver = $label; DriverX = $(if ($label) { $at } else { 0 })
            }
        })
    @{
        Left = $left; Right = $right; Top = $top; Bottom = $bottom; Gap = $gap; Columns = $columns
        Ticks = @(foreach ($v in $scale.Ticks) { @{ Y = (& $toY $v); Text = [string]$v } })
    }
}

# One measurement in words, for the tooltip of its column.
function Format-JuicerTrendPoint {
    param([Parameter(Mandatory)][hashtable]$Point, [datetime]$Now = (Get-Date))
    $at = Get-JuicerTrendDate $Point.Date
    $lines = @(
        $(if ($at) { Format-JuicerWhen $at $Now } else { '' })
        "Media: $([Math]::Round([double]$Point.AvgFps)) FPS$(if ([double]$Point.Low1 -gt 0) { " · 1 % bajo: $([Math]::Round([double]$Point.Low1))" })"
        $(if ([int]$Point.Cap -gt 0) { "Con el ritmo a $([int]$Point.Cap) FPS" } else { '' })
        $(if ($Point.Driver) { "Driver de la gráfica: $($Point.Driver)$(if ($Point.DriverChanged) { ' (nuevo)' })" } else { '' })
        $(if (-not $Point.Comparable) { 'Hecha en otras condiciones: no se compara con la última.' } else { '' })
    )
    @($lines | Where-Object { $_ }) -join "`n"
}

# What the chart says, in writing: for who cannot see it, and to have the numbers at hand. Summary, from
# Get-JuicerGameTrend, is the only thing here that says that something has changed.
function Format-JuicerTrendText {
    param([hashtable]$Trend)
    $points = @(if ($Trend) { $Trend.Points | Where-Object { $_ } })
    if ($points.Count -eq 0) { return 'Todavía no has medido este juego. Con dos medidas o más, aquí verás cómo evoluciona.' }
    if ($points.Count -eq 1) { return 'Mide este juego otra vez para ver cómo evoluciona.' }
    $day = { param($Point) $d = Get-JuicerTrendDate $Point.Date; if ($d) { Format-JuicerLongDate $d } else { '' } }
    $fps = { param($Point) "$([Math]::Round([double]$Point.AvgFps)) FPS de media$(if ([double]$Point.Low1 -gt 0) { " y $([Math]::Round([double]$Point.Low1)) en el 1 % bajo" })" }
    $last = $points[-1]
    $when = & $day $last
    $out = @("$($points.Count) medidas. La última$(if ($when) { ", del ${when}" }): $(& $fps $last).")
    $same = @($points | Where-Object { $_.Comparable })
    if ($same.Count -gt 1) {
        $when = & $day $same[0]
        $out += "La más antigua de las que se pueden comparar con ella$(if ($when) { ", del ${when}" }): $(& $fps $same[0])."
    }
    $other = $points.Count - $same.Count
    if ($other -gt 0) { $out += $(if ($other -eq 1) { '1 se hizo en otras condiciones (otro ritmo, otra pantalla, con batería…) y no se compara.' } else { "$other se hicieron en otras condiciones (otro ritmo, otra pantalla, con batería…) y no se comparan." }) }
    $drivers = @($points | Where-Object { $_.DriverChanged } | ForEach-Object { $when = & $day $_; "$($_.Driver)$(if ($when) { " ($when)" })" })
    if ($drivers.Count -gt 0) { $out += "Driver nuevo de la gráfica: $($drivers -join ', ')." }
    if ($Trend.Summary) { $out += [string]$Trend.Summary }
    $out -join ' '
}

# The two series: told apart by the line (whole or broken) and by the mark (round or square), and not only by the colour.
$script:TrendSeries = @(
    @{ Key = 'Avg'; Text = 'FPS de media'; Color = '#F5B400'; Shape = 'Ellipse'; Broken = $false }
    @{ Key = 'Low1'; Text = '1 % bajo: los peores momentos'; Color = '#4EA1FF'; Shape = 'Rectangle'; Broken = $true }
)

function New-JuicerTrendLine {
    param([double]$X1, [double]$Y1, [double]$X2, [double]$Y2, [string]$Color, [double]$Thick = 1, [switch]$Broken)
    $line = New-Object System.Windows.Shapes.Line
    $line.X1 = $X1; $line.Y1 = $Y1; $line.X2 = $X2; $line.Y2 = $Y2
    $line.Stroke = $Color
    $line.StrokeThickness = $Thick
    if ($Broken) { $line.StrokeDashArray = New-JuicerTrendDash }
    $line
}

# Numbers, never text: a comma for the decimals cannot break them.
function New-JuicerTrendDash {
    $dash = New-Object System.Windows.Media.DoubleCollection
    $dash.Add(3); $dash.Add(2)
    # The comma: PowerShell would hand over its two numbers instead of the collection.
    , $dash
}

# The mark of a measurement, centred on that point: full, or only its edge when it cannot be compared.
function New-JuicerTrendMark {
    param([hashtable]$Series, [double]$X, [double]$Y, [bool]$Full)
    $mark = New-Object "System.Windows.Shapes.$($Series.Shape)"
    $size = $(if ($Series.Shape -eq 'Ellipse') { 10 } else { 9 })
    $mark.Width = $size; $mark.Height = $size
    $mark.Fill = $(if ($Full) { $Series.Color } else { '#1F1F25' })
    $mark.Stroke = $Series.Color
    $mark.StrokeThickness = 2
    ('System.Windows.Controls.Canvas' -as [type])::SetLeft($mark, $X - $size / 2)
    ('System.Windows.Controls.Canvas' -as [type])::SetTop($mark, $Y - $size / 2)
    $mark
}

function New-JuicerTrendLabel {
    param([string]$Text, [double]$X, [double]$Y, [string]$Color = '#90909B')
    $label = New-JuicerUi TextBlock @{ Text = $Text; Foreground = $Color; FontSize = 12 }
    ('System.Windows.Controls.Canvas' -as [type])::SetLeft($label, $X)
    ('System.Windows.Controls.Canvas' -as [type])::SetTop($label, $Y)
    $label
}

# The page's part about how the game has gone: the text always, and the chart from two measurements on.
function Show-JuicerGuiTrend {
    $c = $script:Gui.C
    $trend = if ($script:Gui.Page) { $script:Gui.Page.Trend } else { $null }
    $c.GameTrendText.Text = Format-JuicerTrendText $trend
    $points = @(if ($trend) { $trend.Points | Where-Object { $_ } })
    $c.GameTrendBox.Visibility = $(if ($points.Count -ge 2) { 'Visible' } else { 'Collapsed' })
    $c.GameTrendLegend.Children.Clear()
    if ($points.Count -ge 2) {
        $say = { param($Drawing, $Text) $item = New-JuicerUi StackPanel @{ Orientation = 'Horizontal'; Margin = '0,0,18,4' }; [void]$item.Children.Add($Drawing); [void]$item.Children.Add((New-JuicerUi TextBlock @{ Text = $Text; FontSize = 12; Foreground = '#C8C8D0' })); [void]$c.GameTrendLegend.Children.Add($item) }
        foreach ($s in $script:TrendSeries) {
            $sample = New-JuicerUi Canvas @{ Width = 34; Height = 16; Margin = '0,0,6,0' }
            [void]$sample.Children.Add((New-JuicerTrendLine 0 8 34 8 $s.Color 2 -Broken:$s.Broken))
            [void]$sample.Children.Add((New-JuicerTrendMark $s 17 8 $true))
            & $say $sample $s.Text
        }
        if (@($points | Where-Object { -not $_.Comparable }).Count -gt 0) {
            $sample = New-JuicerUi Canvas @{ Width = 26; Height = 16; Margin = '0,0,6,0' }
            [void]$sample.Children.Add((New-JuicerTrendMark $script:TrendSeries[0] 6 8 $false))
            [void]$sample.Children.Add((New-JuicerTrendMark $script:TrendSeries[1] 20 8 $false))
            & $say $sample 'Hechas en otras condiciones: no comparables'
        }
    }
    Show-JuicerGuiTrendChart
}

# The drawing, at the width it has now. Not on screen yet it has none: it is drawn when it gets it (SizeChanged).
function Show-JuicerGuiTrendChart {
    $canvas = $script:Gui.C.GameTrendChart
    $canvas.Children.Clear()
    $trend = if ($script:Gui.Page) { $script:Gui.Page.Trend } else { $null }
    $points = @(if ($trend) { $trend.Points | Where-Object { $_ } })
    if ($points.Count -lt 2 -or $canvas.ActualWidth -lt 120) { return }
    $at = Get-JuicerTrendLayout $points $canvas.ActualWidth $canvas.Height
    foreach ($t in $at.Ticks) {
        [void]$canvas.Children.Add((New-JuicerTrendLine $at.Left $t.Y $at.Right $t.Y '#33333C'))
        [void]$canvas.Children.Add((New-JuicerTrendLabel $t.Text 0 ($t.Y - 8)))
    }
    foreach ($column in @($at.Columns | Where-Object { $_.Changed })) {
        [void]$canvas.Children.Add((New-JuicerTrendLine $column.X ($at.Top - 16) $column.X $at.Bottom '#90909B' 1 -Broken))
        if ($column.Driver) { [void]$canvas.Children.Add((New-JuicerTrendLabel $column.Driver $column.DriverX ($at.Top - 19) '#C8C8D0')) }
    }
    foreach ($s in $script:TrendSeries) {
        $there = @($at.Columns | Where-Object { $null -ne $_[$s.Key] })
        # The line goes only through what can be compared: joined to the rest, it would say something that was not measured.
        $path = New-Object System.Windows.Media.PointCollection
        foreach ($column in @($there | Where-Object { $_.Comparable })) { $path.Add((New-Object System.Windows.Point ($column.X, $column[$s.Key]))) }
        $line = New-Object System.Windows.Shapes.Polyline
        $line.Points = $path
        $line.Stroke = $s.Color
        $line.StrokeThickness = 2
        if ($s.Broken) { $line.StrokeDashArray = New-JuicerTrendDash }
        [void]$canvas.Children.Add($line)
        foreach ($column in $there) { [void]$canvas.Children.Add((New-JuicerTrendMark $s $column.X $column[$s.Key] $column.Comparable)) }
    }
    # The first and the last date, at the ends of the axis.
    $first = Get-JuicerTrendDate $points[0].Date
    $last = Get-JuicerTrendDate $points[-1].Date
    if ($first) { [void]$canvas.Children.Add((New-JuicerTrendLabel (Format-JuicerWhen $first) $at.Left ($at.Bottom + 5))) }
    if ($last) {
        $label = New-JuicerTrendLabel (Format-JuicerWhen $last) 0 ($at.Bottom + 5)
        ('System.Windows.Controls.Canvas' -as [type])::SetLeft($label, [double]::NaN)
        ('System.Windows.Controls.Canvas' -as [type])::SetRight($label, $canvas.ActualWidth - $at.Right)
        [void]$canvas.Children.Add($label)
    }
    # Over it all, a column for each measurement with its numbers: easier to hit than a mark of 10 pixels.
    # Never past the chart: with two measurements they are wide, and would take the clicks of what is beside.
    for ($i = 0; $i -lt $points.Count; $i++) {
        $from = [Math]::Max(0, $at.Columns[$i].X - $at.Gap / 2)
        $to = [Math]::Min($canvas.ActualWidth, $at.Columns[$i].X + $at.Gap / 2)
        $zone = New-Object System.Windows.Shapes.Rectangle
        $zone.Width = [Math]::Max(1, $to - $from)
        $zone.Height = $at.Bottom - $at.Top + 10
        $zone.Fill = 'Transparent'
        $zone.ToolTip = Format-JuicerTrendPoint $points[$i]
        ('System.Windows.Controls.ToolTipService' -as [type])::SetInitialShowDelay($zone, 100)
        ('System.Windows.Controls.Canvas' -as [type])::SetLeft($zone, $from)
        ('System.Windows.Controls.Canvas' -as [type])::SetTop($zone, $at.Top - 5)
        [void]$canvas.Children.Add($zone)
    }
}

function New-JuicerFindingCard {
    param([hashtable]$Finding)
    $labels = @{ Alto = 'ALTO'; Medio = 'MEDIO'; Bajo = 'BAJO'; Info = 'INFO'; Ok = 'OK' }
    $border = New-JuicerUi Border @{ Background = '#1F1F25'; CornerRadius = '5'; Padding = '10,7'; Margin = '0,3' }
    $grid = New-JuicerUi Grid
    $c0 = New-Object System.Windows.Controls.ColumnDefinition
    $c0.Width = '64'
    $c1 = New-Object System.Windows.Controls.ColumnDefinition
    $c2 = New-Object System.Windows.Controls.ColumnDefinition
    $c2.Width = 'Auto'
    [void]$grid.ColumnDefinitions.Add($c0); [void]$grid.ColumnDefinitions.Add($c1); [void]$grid.ColumnDefinitions.Add($c2)
    $tag = New-JuicerUi TextBlock @{ Text = $labels[$Finding.Severity]; Foreground = $script:GuiSeverityColors[$Finding.Severity]; FontWeight = 'Bold'; FontSize = 12; Margin = '0,1,0,0' }
    [void]$grid.Children.Add($tag)
    $text = New-JuicerUi StackPanel
    Set-JuicerGridColumn $text 1
    [void]$text.Children.Add((New-JuicerUi TextBlock @{ Text = $Finding.Title; TextWrapping = 'Wrap'; FontWeight = $(if ($Finding.Severity -in 'Alto', 'Medio') { 'SemiBold' } else { 'Normal' }) }))
    if ($Finding.Detail) { [void]$text.Children.Add((New-JuicerUi TextBlock @{ Text = $Finding.Detail; TextWrapping = 'Wrap'; Foreground = '#9A9AA5'; Margin = '0,2,0,0'; MaxWidth = 900; HorizontalAlignment = 'Left' })) }
    if ($Finding.Chart) { [void]$text.Children.Add((New-JuicerFrameChart $Finding.Chart)) }
    [void]$grid.Children.Add($text)
    $fix = $Finding.Fix
    $s = if ($fix -and $script:Gui.Snapshot) { $script:Gui.Snapshot.States[$fix] } else { $null }
    if ($s -and $s.State -in 'Pendiente', 'Parcial') {
        $btn = New-JuicerUi Button @{ Content = 'Aplicar'; Tag = $fix; Margin = '8,0,0,0'; VerticalAlignment = 'Top' }
        # «Aplicar» alone does not say what.
        Set-JuicerUiName $btn "Aplicar: $($Finding.Title)"
        Set-JuicerGridColumn $btn 2
        $btn.Add_Click({ Invoke-JuicerGuiApply @([string]$this.Tag) })
        [void]$grid.Children.Add($btn)
    } elseif ($Finding.Go -and $script:GuiPlaces.ContainsKey([string]$Finding.Go)) {
        # Nothing to apply, but there is a tab where it is looked at.
        $btn = New-JuicerUi Button @{ Content = "Ir a $($script:GuiPlaces[[string]$Finding.Go])"; Tag = [string]$Finding.Go; Margin = '8,0,0,0'; VerticalAlignment = 'Top' }
        Set-JuicerUiName $btn "Ir a $($script:GuiPlaces[[string]$Finding.Go]): $($Finding.Title)"
        Set-JuicerGridColumn $btn 2
        $btn.Add_Click({ Open-JuicerGuiPlace ([string]$this.Tag) })
        [void]$grid.Children.Add($btn)
    }
    $border.Child = $grid
    $border
}

# The tabs a finding can send to (its Go), and what they are called.
$script:GuiPlaces = @{ TabMantenimiento = 'Mantenimiento'; TabInicio = 'Arranque' }

# Goes to that tab. In the simple window it is hidden: then the advanced mode is turned on, as its box
# at the top would, and said, because there are more tabs all of a sudden.
function Open-JuicerGuiPlace {
    param([string]$Tab)
    if (-not $script:GuiPlaces.ContainsKey($Tab)) { return }
    $c = $script:Gui.C
    if (-not $script:Gui.Advanced -and $script:AdvancedTabs -contains $Tab) {
        Set-JuicerGuiAdvanced $true
        try { Save-JuicerUiPrefs @{ Advanced = $true } } catch { Write-JuicerLog "No se pudo guardar la preferencia de la ventana: $_" }
        Set-JuicerGuiStatus "$($script:GuiPlaces[$Tab]) está en el modo avanzado, que se ha activado. Se quita arriba a la derecha."
    }
    $c.Tabs.SelectedItem = $c[$Tab]
}

# --- What waits for a restart ---------------------------------------------------------

# Adds to Waiting (id → @{ Kind = 'Reinicio' | 'Sesion'; Id; Undone; Title }) what these results leave
# waiting for a restart or a new sign-in, and takes out what no longer does. Changed back before
# Windows had read it, there is nothing to wait for; but what was already in force when Win Juicer
# opened needs a restart to stop being so. «X» and «X!» are the two sides of one preference.
# Startup programs are left out: they do nothing until the next sign-in anyway.
function Update-JuicerGuiReboot {
    param([hashtable]$Waiting, [object[]]$Results)
    $last = @{}
    foreach ($x in @($Results | Where-Object { $_ -and [string]$_.Reboot -in 'Reinicio', 'Sesion' -and $_.Outcome -in 'Aplicado', 'Deshecho' -and [string]$_.Id -notlike 'inicio-*' })) {
        # The last one wins: turning a preference on can be undoing its «no» and then applying it.
        $last[([string]$x.Id).TrimEnd('!')] = $x
    }
    foreach ($k in $last.Keys) {
        $x = $last[$k]
        $was = $Waiting[$k]
        $undone = $x.Outcome -eq 'Deshecho'
        $same = $was -and $was.Id -eq [string]$x.Id -and -not $was.Undone -and -not $undone
        if ($was -and -not $same) { $Waiting.Remove($k); continue }
        $Waiting[$k] = @{ Kind = [string]$x.Reboot; Id = [string]$x.Id; Undone = $undone; Title = ([string]$x.Title) -replace ': no$' }
    }
}

# What is needed for all of them. @{ Kind = '' | 'Reinicio' | 'Sesion'; Note; Button }. A restart signs in again too.
function Get-JuicerGuiRebootNeed {
    param([hashtable]$Waiting)
    if ($Waiting.Count -eq 0) { return @{ Kind = ''; Note = ''; Button = '' } }
    $what = "completar $(Format-JuicerCount $Waiting.Count 'cambio')"
    if (@($Waiting.Values | Where-Object { $_.Kind -eq 'Reinicio' }).Count -gt 0) { return @{ Kind = 'Reinicio'; Note = "Reinicia para $what"; Button = 'Reiniciar…' } }
    @{ Kind = 'Sesion'; Note = "Cierra sesión y vuelve a entrar para $what"; Button = 'Cerrar sesión…' }
}

# The note in the bar, with its button, and the button of the card on Empezar.
function Show-JuicerGuiReboot {
    $c = $script:Gui.C
    $need = Get-JuicerGuiRebootNeed $script:Gui.RebootIds
    $c.RebootNote.Text = $need.Note
    $c.RebootNote.Visibility = $(if ($need.Kind) { 'Visible' } else { 'Collapsed' })
    foreach ($name in 'BtnReboot', 'BtnHomeReboot') {
        $c[$name].Visibility = $c.RebootNote.Visibility
        if ($need.Button) { $c[$name].Content = $need.Button }
    }
}

# Apart so that no test ever gets here. Without /f: a program with something unsaved can still stop
# it. Returns what went wrong, or ''.
function Restart-JuicerWindows {
    param([switch]$SignOut)
    $r = Invoke-JuicerNative 'shutdown.exe' $(if ($SignOut) { @('/l') } else { @('/r', '/t', '0') })
    if ($r.Code -eq 0) { '' } else { ([string]$r.Output).Trim() + " (código $($r.Code))" }
}

# «Reiniciar…»: asks, and not in the middle of a change nor with one waiting its turn. Looked at again
# after the answer, because while the question is on screen the work goes on.
function Invoke-JuicerGuiRestart {
    $need = Get-JuicerGuiRebootNeed $script:Gui.RebootIds
    if (-not $need.Kind) { return }
    $out = $need.Kind -eq 'Sesion'
    $wait = "Win Juicer está trabajando. Espera a que termine y vuelve a pulsar «$($need.Button)»."
    if ((Get-JuicerGuiCloseState).Action -in 'Refuse', 'Ask') { Show-JuicerGuiMessage $wait 'Warning' | Out-Null; return }
    $text = $(if ($out) { '¿Cerrar sesión ahora?' } else { '¿Reiniciar el equipo ahora?' }) + " Se cerrarán todos los programas: guarda antes lo que tengas abierto.`n`n$(if ($out) { 'Cuando vuelvas a entrar' } else { 'Con el reinicio' }) se completan:"
    $titles = @($script:Gui.RebootIds.Values | ForEach-Object { [string]$_.Title } | Sort-Object)
    if (-not (Confirm-JuicerGui $text 'Warning' -YesText $(if ($out) { 'Cerrar sesión' } else { 'Reiniciar ahora' }) -NoText 'Más tarde' -List $titles)) { return }
    if ((Get-JuicerGuiCloseState).Action -in 'Refuse', 'Ask') { Show-JuicerGuiMessage $wait 'Warning' | Out-Null; return }
    $failed = Restart-JuicerWindows -SignOut:$out
    if ($failed) { Show-JuicerGuiMessage "Windows no ha querido $(if ($out) { 'cerrar la sesión' } else { 'reiniciar' }): hazlo desde el menú Inicio.`n`nDetalle técnico: $failed" 'Warning' | Out-Null }
}

# The findings of the last review, with what has been applied since: one whose tweak is in place now
# is «hecho», not a problem with its «Aplicar» button. States is the snapshot's; RebootIds, what waits
# for a restart. The ones about several tweaks at once stay as they are until the next review.
function Update-JuicerFindingsForState {
    param([object[]]$Findings, [hashtable]$States, [string[]]$RebootIds = @())
    foreach ($f in @($Findings | Where-Object { $_ })) {
        $s = if ($f.Fix -and $States) { $States[[string]$f.Fix] } else { $null }
        if (-not $s -or $s.State -ne 'Aplicado' -or $f.Severity -notin 'Alto', 'Medio', 'Bajo') { $f; continue }
        $done = $f.Clone()
        $done.Severity = 'Ok'
        $done.Title = "$($f.Title): hecho$(if ($RebootIds -contains [string]$f.Fix) { ' (falta reiniciar)' })"
        $done
    }
}

# After applying or undoing, and every time the state is read again. What was undone may be a problem
# again, and only a new review can tell.
function Update-JuicerGuiFindings {
    param([object[]]$Results = @())
    $undone = @($Results | Where-Object { $_ -and $_.Outcome -eq 'Deshecho' })
    if (@($script:Gui.Findings).Count -eq 0) { return }
    # The sentence counts what there was in the review: with less left, it would no longer be true.
    $left = @($script:Gui.Findings | Where-Object { $_.Severity -in 'Alto', 'Medio' }).Count
    $script:Gui.Findings = @(Update-JuicerFindingsForState $script:Gui.Findings $script:Gui.Snapshot.States @($script:Gui.RebootIds.Keys | Where-Object { $script:Gui.RebootIds[$_].Kind -eq 'Reinicio' }))
    if (@($script:Gui.Findings | Where-Object { $_.Severity -in 'Alto', 'Medio' }).Count -ne $left) { $script:Gui.AuditTrend = '' }
    Show-JuicerGuiAudit $script:Gui.Findings
    if ($undone.Count -gt 0 -and -not $script:Gui.AuditRunning) { Start-JuicerGuiAudit -Quiet }
}

function Show-JuicerGuiAudit {
    param([object[]]$Findings)
    $p = $script:Gui.C.AuditPanel
    $p.Children.Clear()
    # The connection test first: it is what has just been asked for. With its time, because it stays here.
    $net = $script:Gui.Connection
    if ($net) {
        [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = "Tu conexión ($((Format-JuicerWhen $net.At).ToLowerInvariant()))"; Foreground = '#F5B400'; FontWeight = 'SemiBold'; FontSize = 14; Margin = '0,4,0,4' }))
        foreach ($f in @($net.Findings)) { [void]$p.Children.Add((New-JuicerFindingCard $f)) }
        [void]$p.Children.Add((New-JuicerUi Border @{ Height = 10 }))
    }
    [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = 'Este equipo'; Foreground = '#F5B400'; FontWeight = 'SemiBold'; FontSize = 14; Margin = '0,4,0,4' }))
    foreach ($l in (Format-JuicerHardwareSummary $script:Gui.Hw)) { [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = $l; TextWrapping = 'Wrap'; Margin = '0,1' })) }
    if (@($script:Gui.Measure).Count -gt 0) {
        [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = 'Antes y después'; Foreground = '#F5B400'; FontWeight = 'SemiBold'; FontSize = 14; Margin = '0,14,0,4' }))
        foreach ($f in $script:Gui.Measure) { [void]$p.Children.Add((New-JuicerFindingCard $f)) }
    }
    # What has changed since the last review the person asked for.
    if ($script:Gui.AuditTrend) { [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = $script:Gui.AuditTrend; Foreground = '#C8C8D0'; TextWrapping = 'Wrap'; MaxWidth = 900; HorizontalAlignment = 'Left'; Margin = '0,14,0,0' })) }
    $top = @($Findings | Where-Object { $_.Severity -in 'Alto', 'Medio' } | Sort-Object { $script:SeverityOrder[$_.Severity] })
    if ($top.Count -gt 0) {
        [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = 'Lo que más rinde arreglar'; Foreground = '#F5B400'; FontWeight = 'SemiBold'; FontSize = 14; Margin = '0,14,0,4' }))
        foreach ($f in $top) { [void]$p.Children.Add((New-JuicerFindingCard $f)) }
    } elseif (@($Findings).Count -gt 0) {
        [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = 'No hay nada grave. «Aplicar lo recomendado» exprime lo que queda.'; Foreground = '#4CC38A'; Margin = '0,14,0,4' }))
    }
    $area = ''
    foreach ($f in @($Findings | Where-Object { $_.Severity -notin 'Alto', 'Medio' })) {
        if ($f.Area -ne $area) {
            $area = $f.Area
            [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = $area; Foreground = '#F5B400'; FontWeight = 'SemiBold'; FontSize = 14; Margin = '0,14,0,4' }))
        }
        [void]$p.Children.Add((New-JuicerFindingCard $f))
    }
}

function Show-JuicerGuiDebloat {
    param([object[]]$Apps)
    $p = $script:Gui.C.DebloatPanel
    $p.Children.Clear()
    # Reading it again must not lose what is ticked.
    $keep = @(Get-JuicerCheckedTags $script:Gui.AppChecks)
    $script:Gui.AppChecks = @{}
    $headers = @{ Seguro = 'Seguras de quitar'; Opcional = 'Opcionales: léelas antes'; Cuidado = 'Con cuidado: algo depende de ellas' }
    foreach ($class in 'Seguro', 'Opcional', 'Cuidado') {
        $in = @($Apps | Where-Object { $_.Class -eq $class })
        if ($in.Count -eq 0) { continue }
        [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = $headers[$class]; Foreground = '#F5B400'; FontWeight = 'SemiBold'; FontSize = 14; Margin = '0,12,0,4' }))
        $wrap = New-JuicerUi WrapPanel
        foreach ($a in $in) {
            # What it is, in sight and not in a tooltip: it is what somebody needs to decide.
            $row = New-JuicerUi StackPanel
            [void]$row.Children.Add((New-JuicerUi TextBlock @{ Text = $a.Title; TextWrapping = 'Wrap' }))
            $about = @(
                @{ Text = $a.What; Foreground = '#9A9AA5' }
                @{ Text = $(if ($a.Need) { "Necesaria aquí: $($a.Need)" } else { '' }); Foreground = '#F5B400' }
                @{ Text = $(if ($a.Retired) { "$($a.Retired): puede que no se pueda volver a instalar." } else { '' }); Foreground = '#F5B400' }
            )
            foreach ($line in $about) {
                if (-not $line.Text) { continue }
                $line.FontSize = 12
                $line.TextWrapping = 'Wrap'
                [void]$row.Children.Add((New-JuicerUi TextBlock $line))
            }
            $cb = New-JuicerUi CheckBox @{ Content = $row; Tag = $a.Name; Width = 367; Margin = '0,4,8,8'; VerticalContentAlignment = 'Top' }
            Set-JuicerUiName $cb "$($a.Title)$(if ($a.Need) { ', necesaria en este equipo' })"
            $script:Gui.AppChecks[$a.Name] = @{ Check = $cb; App = $a }
            [void]$wrap.Children.Add($cb)
        }
        [void]$p.Children.Add($wrap)
    }
    foreach ($t in @(Get-JuicerCatalog | Where-Object { $_.Category -eq 'Apps' })) {
        $s = $script:Gui.Snapshot.States[$t.Id]
        if (-not $s -or $s.State -notin 'Pendiente', 'Parcial') { continue }
        [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = 'Otros'; Foreground = '#F5B400'; FontWeight = 'SemiBold'; FontSize = 14; Margin = '0,12,0,4' }))
        $cb = New-JuicerUi CheckBox @{ Content = $t.Title; Tag = $t.Id; ToolTip = (Get-JuicerGuiTweakTip $t) }
        $script:Gui.AppChecks[$t.Id] = @{ Check = $cb; Tweak = $t }
        [void]$p.Children.Add($cb)
    }
    foreach ($k in $keep) { if ($script:Gui.AppChecks.ContainsKey($k)) { $script:Gui.AppChecks[$k].Check.IsChecked = $true } }
    if ($script:Gui.AppChecks.Count -eq 0) {
        [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = 'No queda instalada ninguna de las apps que Win Juicer sabe quitar.'; Foreground = '#4CC38A'; Margin = '0,12' }))
    }
}

function Show-JuicerGuiApps {
    $p = $script:Gui.C.AppsPanel
    $p.Children.Clear()
    # What winget says arrives up to two minutes after opening the tab: what was ticked meanwhile stays.
    $keep = @(Get-JuicerCheckedTags $script:Gui.InstallChecks)
    $script:Gui.InstallChecks = @{}
    $script:Gui.AppCols = @()
    $suggest = Get-JuicerAppSuggestions $script:Gui.Hw
    $installed = $script:Gui.Installed
    foreach ($cat in $script:WingetCategories) {
        $col = New-JuicerUi StackPanel @{ Width = 290; Margin = '0,0,14,6' }
        [void]$col.Children.Add((New-JuicerUi TextBlock @{ Text = $cat; Foreground = '#F5B400'; FontWeight = 'SemiBold'; FontSize = 14; TextWrapping = 'Wrap'; Margin = '0,10,0,4' }))
        $boxes = @()
        foreach ($a in @(Get-JuicerWingetApps | Where-Object { $_.Category -eq $cat })) {
            $has = $installed -and $installed.ContainsKey($a.Id.ToLowerInvariant())
            $sug = $suggest.Contains($a.Id)
            $label = $(if ($sug -and -not $has) { '★ ' } else { '' }) + $a.Name + $(if ($has) { '  ✓' } else { '' })
            $cb = New-JuicerUi CheckBox @{ Content = $label; Tag = $a.Id; ToolTip = (New-JuicerTip @($a.What, $(if ($sug) { "Para este equipo: $($suggest[$a.Id])" }), "winget: $($a.Id)")) }
            if ($has) { $cb.Foreground = '#4CC38A' }
            if ($keep -contains $a.Id) { $cb.IsChecked = $true }
            $cb.Add_Click({ Update-JuicerGuiInstallCount })
            $script:Gui.InstallChecks[$a.Id] = @{ Check = $cb; App = $a; Suggested = $sug; Installed = $has }
            [void]$col.Children.Add($cb)
            $boxes += $cb
        }
        [void]$p.Children.Add($col)
        $script:Gui.AppCols += @{ Col = $col; Boxes = $boxes }
    }
    Set-JuicerGuiSearch
    Update-JuicerGuiInstallCount
}

# The search only hides: what was ticked before stays ticked and is installed (the question names it).
function Set-JuicerGuiSearch {
    $q = ([string]$script:Gui.C.SearchBox.Text).Trim()
    foreach ($e in $script:Gui.InstallChecks.Values) {
        $match = (Test-JuicerContains $e.App.Name $q) -or (Test-JuicerContains $e.App.What $q) -or (Test-JuicerContains $e.App.Id $q)
        $e.Check.Visibility = $(if ($match) { 'Visible' } else { 'Collapsed' })
    }
    $any = $false
    foreach ($group in @($script:Gui.AppCols | Where-Object { $_ })) {
        $shown = @($group.Boxes | Where-Object { $_.Visibility -eq 'Visible' }).Count -gt 0
        $group.Col.Visibility = $(if ($shown) { 'Visible' } else { 'Collapsed' })
        if ($shown) { $any = $true }
    }
    $none = $script:Gui.C.AppSearchNone
    $none.Text = "Ningún programa coincide con «$q»."
    $none.Visibility = $(if ($q -and -not $any) { 'Visible' } else { 'Collapsed' })
}

# How many would be installed, hidden by the search or not.
function Update-JuicerGuiInstallCount {
    $n = @(Get-JuicerCheckedTags $script:Gui.InstallChecks).Count
    $script:Gui.C.BtnInstall.Content = $(if ($n -gt 0) { "Instalar seleccionados ($n)" } else { 'Instalar seleccionados' })
}

function Show-JuicerGuiStartup {
    param([object[]]$Items)
    $script:Gui.Startup = @($Items)
    $p = $script:Gui.C.StartupPanel
    $p.Children.Clear()
    $script:Gui.C.BtnStartupStore.Visibility = $(if (@($Items | Where-Object { $_ -and $_.ReadOnly }).Count -gt 0) { 'Visible' } else { 'Collapsed' })
    if (@($Items).Count -eq 0) { [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = 'No hay nada configurado para arrancar al iniciar sesión.'; Foreground = '#4CC38A' })); return }
    # What has been clicked and is still waiting shows as it was left, not as it was read.
    $waiting = @{}
    foreach ($q in $script:Gui.Queue) { if ($q.Work -eq 'Startup' -and $q.Arguments.Item) { $waiting[[string]$q.Arguments.Item.Id] = [bool]$q.Arguments.Enable } }
    # What is on first, and among that the entries Windows measured slowing the boot, slowest first.
    foreach ($i in @($Items | Sort-Object { -not $_.Enabled }, { -[double]$_.BootDelay }, { $_.Name })) {
        # In columns, with a gap between them: a long name is cut before it touches what follows.
        $row = New-JuicerGuiRow @('270', '190', '100', '70', '*')
        $vc = @{ Prescindible = '#4CC38A'; Opcional = '#F5B400'; Necesario = '#4EA1FF' }
        $verdict = $(if ($i.Verdict) { $i.Verdict.ToLowerInvariant() } else { '' })
        # Seconds Windows itself measured this entry holding the boot back; nothing when it has no data.
        $delay = Format-JuicerBootDelay $i.BootDelay
        $slow = Test-JuicerBootDelaySlow $i.BootDelay
        $cells = @(
            @{ Text = $i.Name }
            @{ Text = $i.Source; Foreground = '#9A9AA5' }
            @{ Text = $verdict; Foreground = $(if ($i.Verdict) { $vc[$i.Verdict] } else { '#9A9AA5' }) }
            @{ Text = $delay; Foreground = $(if ($slow) { '#F5B400' } else { '#9A9AA5' }); FontWeight = $(if ($slow) { 'SemiBold' } else { 'Normal' }) }
            # A Store app has no command to show, and its switch is off: here it says where it is changed.
            @{ Text = $(if ($i.ReadOnly -and $i.How) { [string]$i.How } else { $i.Command }); Foreground = '#90909B' }
        )
        for ($k = 0; $k -lt $cells.Count; $k++) {
            $cell = New-JuicerUi TextBlock $cells[$k]
            $cell.TextTrimming = 'CharacterEllipsis'
            $cell.Margin = '0,0,12,0'
            Set-JuicerGridColumn $cell $k
            [void]$row.Children.Add($cell)
        }
        $late = $delay.TrimStart('+')
        $delayTip = if ($delay) { "Windows midió que $($i.Name) tardó $late más de lo normal en un arranque lento (últimos 30 días)." }
        # Apps from the Store: only Windows can change them, and the box says where.
        $how = if ($i.ReadOnly -and $i.How -and -not (Test-JuicerContains $i.Why $i.How)) { [string]$i.How } else { '' }
        $on = if ($waiting.ContainsKey([string]$i.Id)) { $waiting[[string]$i.Id] } else { [bool]$i.Enabled }
        $cb = New-JuicerUi CheckBox @{ Content = $row; Tag = $i; IsChecked = $on; ToolTip = (New-JuicerTip @($how, $i.Why, $delayTip, $i.Command)); Style = $script:Gui.Window.FindResource('Switch') }
        Set-JuicerUiName $cb ((@($i.Name, $verdict, $(if ($delay) { "tardó $late más de lo normal en un arranque" }), $(if ($i.ReadOnly) { [string]$i.How })) | Where-Object { $_ }) -join ', ')
        if ($i.ReadOnly) { $cb.IsEnabled = $false }
        $cb.Add_Click({
                $item = $this.Tag
                # If the work fails the box must not keep the state the user clicked: redraw the real one.
                Start-JuicerGuiTask "Cambiando $($item.Name)…" 'Startup' @{ Item = $item; Enable = [bool]$this.IsChecked } -Key "arranque|$($item.Id)" -Done {
                    param($r)
                    Show-JuicerGuiStartup $r.Items
                    $bad = @($r.Results | Where-Object { $_.Outcome -eq 'Error' })
                    if ($bad.Count -gt 0) { Show-JuicerGuiMessage (Format-JuicerResultsText $r.Results) 'Warning' | Out-Null }
                    Show-JuicerGuiUndo
                } -Failed { Show-JuicerGuiStartup @($script:Gui.Startup) }
            })
        [void]$p.Children.Add($cb)
    }
}

function Show-JuicerGuiUndo {
    $c = $script:Gui.C
    $c.UndoPanel.Children.Clear()
    # Drawn again behind the person's back too (after a quiet reading): what is ticked stays.
    $keep = @(Get-JuicerCheckedTags $script:Gui.UndoChecks)
    $script:Gui.UndoChecks = @{}
    Update-JuicerGuiUndoCount
    $journal = Read-JuicerJournalSafe
    # Nothing to undo: the buttons say so by being off.
    Set-JuicerGuiButton 'BtnUndoChecked' ($journal.Count -gt 0) 'No hay cambios de Win Juicer que deshacer.'
    Set-JuicerGuiButton 'BtnUndoAll' ($journal.Count -gt 0) 'No hay cambios de Win Juicer que deshacer.'
    if ($script:JournalReadError) {
        Set-JuicerGuiButton 'BtnUndoChecked' $false 'No se puede leer el diario de cambios.'
        Set-JuicerGuiButton 'BtnUndoAll' $false 'No se puede leer el diario de cambios.'
    }
    if ($script:JournalReadError -and $script:JournalReadKind -eq 'Ocupado') {
        $c.UndoNote.Text = 'No se puede leer el diario de cambios ahora mismo: puede que lo esté usando otro programa. Espera un momento y pulsa F5. Diario: ' + (Get-JuicerJournalPath)
        [void]$c.UndoPanel.Children.Add((New-JuicerUi TextBlock @{ Text = 'No se puede leer el diario de cambios ahora mismo.'; Foreground = '#F5B400' }))
        return
    }
    if ($script:JournalReadError) {
        $c.UndoNote.Text = 'El diario de cambios está dañado y no se puede leer, así que esta lista sale vacía. No lo borres: guarda el estado original de cada ajuste. Cierra y abre Win Juicer: si hay una copia, te ofrecerá recuperarla. Diario: ' + (Get-JuicerJournalPath)
        [void]$c.UndoPanel.Children.Add((New-JuicerUi TextBlock @{ Text = 'No se puede leer el diario de cambios.'; Foreground = '#F5B400' }))
        return
    }
    $c.UndoNote.Text = 'Deshacer devuelve cada cambio a como estaba antes de que Win Juicer lo tocara por primera vez. Lo último que hiciste, arriba. Las apps quitadas se reinstalan vacías desde Microsoft Store, sólo en tu cuenta.'
    $c.UndoNote.ToolTip = "Todo está apuntado en el diario: $(Get-JuicerJournalPath)"
    if ($journal.Count -eq 0) {
        [void]$c.UndoPanel.Children.Add((New-JuicerUi TextBlock @{ Text = 'Todavía no hay nada que deshacer. Lo que Win Juicer cambie en tu PC irá saliendo aquí, con su fecha, para devolverlo a como estaba.'; TextWrapping = 'Wrap'; Margin = '0,8,0,0' }))
        return
    }
    foreach ($batch in @(Group-JuicerUndoBatches $journal)) {
        [void]$c.UndoPanel.Children.Add((New-JuicerGuiUndoHead $batch.Title @($batch.Items | ForEach-Object { [string]$_.Id })))
        foreach ($e in $batch.Items) { [void]$c.UndoPanel.Children.Add((New-JuicerGuiUndoRow $e ([bool]($keep -contains $e.Id)))) }
    }
    Update-JuicerGuiUndoCount
}

# When something was done, as it would be said: «Hoy, 17:42», «Ayer, 9:05», «26 de diciembre, 21:10».
# The same whatever the language of Windows.
function Format-JuicerWhen {
    param([datetime]$At, [datetime]$Now = (Get-Date))
    $days = ($Now.Date - $At.Date).Days
    $day = if ($days -eq 0) { 'Hoy' } elseif ($days -eq 1) { 'Ayer' } elseif ($At.Year -eq $Now.Year) { '{0} de {1}' -f $At.Day, $script:ReleaseMonths[$At.Month - 1] } else { Format-JuicerReleaseDate $At }
    '{0}, {1}' -f $day, $At.ToString('H:mm', [Globalization.CultureInfo]::InvariantCulture)
}

# The journal as somebody remembers it: what was done in one go, together, and the last thing first.
# Two minutes without a change start another one. What has a date nobody can read goes at the end.
# Each: @{ Title; Items }. The journal is only read.
function Group-JuicerUndoBatches {
    param([object[]]$Entries, [datetime]$Now = (Get-Date))
    $dated = @()
    $odd = @()
    $n = 0
    foreach ($e in @($Entries | Where-Object { $_ })) {
        # AppliedAt and not LastAppliedAt, which moves when it is applied again.
        $at = ConvertTo-JuicerSortDate $e.AppliedAt
        if ($at -eq [datetime]::MinValue) { $odd += $e } else { $dated += @{ When = $at; Nth = $n; Entry = $e } }
        $n++
    }
    $batches = New-Object System.Collections.ArrayList
    $before = $null
    foreach ($x in @($dated | Sort-Object { $_.When }, { $_.Nth } -Descending)) {
        if ($null -eq $before -or ($before - $x.When).TotalMinutes -gt 2) { [void]$batches.Add(@{ Start = $x.When; Items = (New-Object System.Collections.ArrayList) }) }
        [void]$batches[$batches.Count - 1].Items.Add($x.Entry)
        # Backwards in time, so the last one looked at is when it began.
        $batches[$batches.Count - 1].Start = $x.When
        $before = $x.When
    }
    foreach ($b in $batches) { @{ Title = "$(Format-JuicerWhen $b.Start $Now) · $(Format-JuicerCount $b.Items.Count 'cambio')"; Items = @($b.Items) } }
    if ($odd.Count -gt 0) { @{ Title = "Sin una fecha que se pueda leer · $(Format-JuicerCount $odd.Count 'cambio')"; Items = $odd } }
}

# The title of a batch, with «todos» and «ninguno» for it.
function New-JuicerGuiUndoHead {
    param([string]$Title, [string[]]$Ids)
    $dock = New-JuicerUi DockPanel @{ Margin = '0,12,0,4' }
    $both = New-JuicerUi StackPanel @{ Orientation = 'Horizontal'; Margin = '0,0,-6,0' }
    ('System.Windows.Controls.DockPanel' -as [type])::SetDock($both, 'Right')
    foreach ($label in 'todos', 'ninguno') {
        $b = New-JuicerUi Button @{ Content = $label; Tag = @{ Ids = $Ids; On = ($label -eq 'todos') }; Padding = '7,1'; Margin = '0,0,6,0'; FontSize = 12 }
        Set-JuicerUiName $b "$(if ($label -eq 'todos') { 'Marcar todos' } else { 'Desmarcar todos' }): $Title"
        $b.Add_Click({
                foreach ($id in $this.Tag.Ids) { if ($script:Gui.UndoChecks[$id]) { $script:Gui.UndoChecks[$id].IsChecked = [bool]$this.Tag.On } }
                Update-JuicerGuiUndoCount
            })
        [void]$both.Children.Add($b)
    }
    [void]$dock.Children.Add($both)
    [void]$dock.Children.Add((New-JuicerUi TextBlock @{ Text = $Title; Foreground = '#F5B400'; FontWeight = 'SemiBold'; FontSize = 14; VerticalAlignment = 'Center' }))
    $dock
}

# One change: its name, what undoing it needs afterwards and, if it was applied again another day, when.
# An app Microsoft no longer offers can only fail to come back: its row can leave the list instead.
function New-JuicerGuiUndoRow {
    param($Entry, [bool]$Checked)
    $row = New-JuicerUi TextBlock @{ TextWrapping = 'Wrap' }
    $say = @([string]$Entry.Title)
    $add = {
        param([string]$Text, [string]$Color)
        $run = New-Object System.Windows.Documents.Run $Text
        if ($Color) { $run.Foreground = $Color; $run.FontSize = 12 }
        [void]$row.Inlines.Add($run)
    }
    & $add ([string]$Entry.Title) ''
    if ([string]$Entry.Reboot -in 'Reinicio', 'Sesion') {
        & $add $(if ($Entry.Reboot -eq 'Reinicio') { '  ↻ reinicio' } else { '  ↻ sesión' }) '#9A9AA5'
        $say += $(if ($Entry.Reboot -eq 'Reinicio') { 'pide reiniciar' } else { 'pide volver a entrar' })
    }
    $first = ConvertTo-JuicerSortDate $Entry.AppliedAt
    $again = ConvertTo-JuicerSortDate $Entry.LastAppliedAt
    # Seconds apart it is the same time: LastAppliedAt is written when the change is finished.
    if ($first -ne [datetime]::MinValue -and ($again - $first).TotalMinutes -gt 2) {
        $text = "aplicado otra vez: $((Format-JuicerWhen $again).ToLowerInvariant())"
        & $add "  $text" '#9A9AA5'
        $say += $text
    }
    $gone = Test-JuicerAppGone ([string]$Entry.Id)
    if ($gone) {
        & $add '  Microsoft ya no la ofrece' '#F5B400'
        $say += 'Microsoft ya no la ofrece'
    }
    $cb = New-JuicerUi CheckBox @{ Content = $row; Tag = $Entry.Id; IsChecked = $Checked; VerticalContentAlignment = 'Top' }
    Set-JuicerUiName $cb ($say -join ', ')
    $cb.Add_Click({ Update-JuicerGuiUndoCount })
    $script:Gui.UndoChecks[[string]$Entry.Id] = $cb
    if (-not $gone) { return $cb }
    $dock = New-JuicerUi DockPanel
    $b = New-JuicerUi Button @{ Content = 'Quitar de la lista'; Tag = [string]$Entry.Id; Style = $script:Gui.Window.FindResource('Quiet'); Margin = '12,0,0,0'; Padding = '0,3'; ToolTip = 'No cambia nada en el equipo: la app sigue quitada, y deja de salir aquí' }
    Set-JuicerUiName $b "Quitar de la lista: $($Entry.Title)"
    $b.Add_Click({ Invoke-JuicerGuiForgetApp @([string]$this.Tag) })
    ('System.Windows.Controls.DockPanel' -as [type])::SetDock($b, 'Right')
    [void]$dock.Children.Add($b)
    [void]$dock.Children.Add($cb)
    $dock
}

# How many would be undone, on the button.
function Update-JuicerGuiUndoCount {
    $n = @(Get-JuicerCheckedTags $script:Gui.UndoChecks).Count
    $script:Gui.C.BtnUndoChecked.Content = $(if ($n -gt 0) { "Deshacer seleccionados ($n)" } else { 'Deshacer seleccionados' })
}

# The ones that are ticked, here or in Ajustes, with the question before; the last thing first, as
# «Deshacer todo» does: one may rest on another.
function Invoke-JuicerGuiUndoSome {
    param([string[]]$Ids)
    $journal = Read-JuicerJournalSafe
    $entries = @($journal | Where-Object { $Ids -contains [string]$_.Id })
    if ($entries.Count -eq 0) { return }
    [array]::Reverse($entries)
    $p = Format-JuicerPreviewLines $entries -Max $entries.Count
    $head = if ($entries.Count -eq 1) { 'Se devolverá este cambio a como estaba:' } else { "Se devolverán estos $($entries.Count) cambios a como estaban:" }
    if (-not (Confirm-JuicerGui "$head`n`n$($p.Lines -join "`n")$(if ($p.Note) { "`n`n$($p.Note)" })`n`n¿Seguir?" -YesText 'Deshacer')) { return }
    Start-JuicerGuiUndo @($entries | ForEach-Object { [string]$_.Id })
}

# Of a run that undid things, the apps that failed to come back because the Store does not have them.
function Get-JuicerGuiGoneApps {
    param([object[]]$Results)
    @(foreach ($r in @($Results | Where-Object { $_ -and $_.Outcome -eq 'Error' -and [string]$_.Id -like 'app:?*' })) {
            $id = [string]$r.Id
            if ((Test-JuicerAppGone $id) -or ([string]$r.Message).Contains((Format-JuicerAppGone $id.Substring(4)))) { $id }
        })
}

# Off the list of Deshacer, if the person says so: with its entry there, «Deshacer todo» would fail for ever.
function Invoke-JuicerGuiForgetApp {
    param([string[]]$Ids)
    $ids2 = @($Ids | Where-Object { $_ })
    if ($ids2.Count -eq 0) { return }
    $names = @($ids2 | ForEach-Object { $app = Find-JuicerDebloatApp $_.Substring(4); if ($app) { $app.Title } else { $_.Substring(4) } })
    $ask = if ($ids2.Count -eq 1) {
        "$($names[0]) no se puede reinstalar`n`nLa Tienda de Microsoft ya no ofrece esta app. Quitarla de la lista de Deshacer no cambia nada en el equipo: sigue quitada, y Win Juicer deja de intentar traerla de vuelta.`n`n¿La quito de la lista de Deshacer?"
    } else {
        "Hay $($ids2.Count) apps que no se pueden reinstalar`n`nLa Tienda de Microsoft ya no ofrece $(($names | Select-Object -First ($names.Count - 1)) -join ', ') ni $($names[-1]). Quitarlas de la lista de Deshacer no cambia nada en el equipo: siguen quitadas, y Win Juicer deja de intentar traerlas de vuelta.`n`n¿Las quito de la lista de Deshacer?"
    }
    if (-not (Confirm-JuicerGui $ask 'Warning' -YesText 'Quitar de la lista' -NoText 'Dejar como está')) { return }
    Start-JuicerGuiTask 'Quitando de la lista de Deshacer…' 'ForgetApp' @{ Ids = $ids2 } -Key ('olvidar|' + ($ids2 -join ',')) -Failed { Show-JuicerGuiUndo } -Done {
        Show-JuicerGuiUndo
        Show-JuicerGuiHome
        Set-JuicerGuiStatus 'Hecho: ya no sale en Deshacer. En el equipo no ha cambiado nada.'
    }
}

# «Quitar Win Juicer de este PC…», with what would go and what would stay already looked up (R: the
# UninstallPlan work). A Warning: the button that Enter presses is the one that does nothing.
function Invoke-JuicerGuiUninstall {
    param([hashtable]$R)
    if (-not $R.Plan) {
        Show-JuicerGuiMessage "No se ha quitado nada`n`nSin leer el diario de cambios no se pueden deshacer.`n`n$($R.Error)" 'Warning' | Out-Null
        return
    }
    $keep = [bool]$script:Gui.C.ChkKeepRecords.IsChecked
    if (-not (Confirm-JuicerGui (Format-JuicerUninstallConfirm $R.Plan -KeepRecords:$keep) 'Warning' -YesText 'Quitar Win Juicer')) { return }
    Start-JuicerGuiTask 'Quitando Win Juicer…' 'Uninstall' @{ Keep = $keep } -Key 'quitar' -Failed { Start-JuicerGuiSnapshotRefresh } -Done { param($x) Complete-JuicerGuiUninstall $x }
}

# Done: nothing that was waiting may run any more, because it would write in what is about to go, and
# the window closes, which is when its folders are deleted. Closing goes the usual way, so the content
# protection, if it is on, is checked as always (Complete-JuicerGuiClose). Stopped halfway:
# everything is still there, and the lists say how it is now.
function Complete-JuicerGuiUninstall {
    param([hashtable]$R)
    Update-JuicerGuiReboot $script:Gui.RebootIds $R.Results
    if ($R.Ok) {
        $script:Gui.Queue.Clear()
        $script:Gui.UpdateOnClose = $null
        Update-JuicerGuiPendingWatch @()
        $script:Gui.LaterTimer.Stop()
        $need = Get-JuicerGuiRebootNeed $script:Gui.RebootIds
        Show-JuicerGuiMessage "$($R.Message)$(if ($need.Note) { "`n`n$($need.Note)." })" -OkText 'Cerrar Win Juicer' | Out-Null
        $script:Gui.Window.Close()
        return
    }
    Show-JuicerGuiReboot
    Show-JuicerGuiUndo
    Update-JuicerGuiPendingWatch $R.Pending
    Start-JuicerGuiSnapshotRefresh
    Show-JuicerGuiMessage $R.Message 'Warning' | Out-Null
}

function Show-JuicerGuiMyths {
    $p = $script:Gui.C.MythsPanel
    $p.Children.Clear()
    [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = 'Los «trucos» que circulan y Win Juicer no hace, o hace de otra forma. O no hacen nada medible, o rompen algo, o las dos cosas.'; Foreground = '#9A9AA5'; TextWrapping = 'Wrap'; Margin = '0,8,0,4' }))
    foreach ($m in (Get-JuicerMyths)) {
        [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = "× $($m.Title)"; Foreground = '#F5B400'; FontWeight = 'SemiBold'; TextWrapping = 'Wrap'; Margin = '0,12,0,2' }))
        [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = $m.Why; TextWrapping = 'Wrap'; Foreground = '#C8C8D0'; Margin = '12,0,0,0' }))
    }
}

# What waits for a game to close, in one sentence; '' when nothing does.
function Format-JuicerGuiOnClose {
    param([object[]]$Results, [bool]$Undo)
    $n = @($Results | Where-Object { $_ -and $_.Outcome -eq 'Pendiente' }).Count
    if ($n -eq 0) { return '' }
    if ($n -eq 1) { return "1 se $(if ($Undo) { 'deshará' } else { 'aplicará' }) al cerrar el juego." }
    "$n se $(if ($Undo) { 'desharán' } else { 'aplicarán' }) al cerrar cada juego."
}

# What a finished run did, in few words. Pure. @{ Title; Text; Errors }, or $null when nothing was done
# for real (a simulation, or no results).
function Get-JuicerGuiRunSummary {
    param([object[]]$Results, $RestorePoint, [bool]$Undo)
    $all = @($Results | Where-Object { $_ })
    if ($all.Count -eq 0 -or @($all | Where-Object { $_.Outcome -eq 'Simulado' }).Count -gt 0) { return $null }
    $n = @{}
    foreach ($x in $all) { $n[[string]$x.Outcome] = 1 + [int]$n[[string]$x.Outcome] }
    $did = @()
    if ($n.Aplicado) { $did += Format-JuicerCount $n.Aplicado 'cambio aplicado' 'cambios aplicados' }
    if ($n.Deshecho) { $did += Format-JuicerCount $n.Deshecho 'cambio deshecho' 'cambios deshechos' }
    $title = if ($did.Count -gt 0) {
        "Hecho: $($did -join ' y ')$(if ($n.Error) { ", y $($n.Error) $(if ($n.Error -eq 1) { 'ha' } else { 'han' }) fallado" })"
    } elseif ($n.Error) {
        'No se ha podido hacer'
    } elseif ($n.NoSeMantuvo) {
        'Windows no lo ha conservado'
    } elseif ($n.Pendiente) {
        'Falta cerrar el juego'
    } else {
        'No había nada que cambiar'
    }
    $rest = @()
    if ($n.YaEstaba) { $rest += $(if ($n.YaEstaba -eq 1) { '1 ya estaba así' } else { "$($n.YaEstaba) ya estaban así" }) }
    if ($n.NoAplica) { $rest += $(if ($n.NoAplica -eq 1) { '1 no aplica en este equipo' } else { "$($n.NoAplica) no aplican en este equipo" }) }
    if ($n.NadaQueDeshacer) { $rest += "$($n.NadaQueDeshacer) sin nada que deshacer" }
    if ($n.NoSeMantuvo) { $rest += $(if ($n.NoSeMantuvo -eq 1) { '1 no lo ha conservado Windows' } else { "$($n.NoSeMantuvo) no los ha conservado Windows" }) }
    # A change that went through can carry something to know: only the whole list has it.
    $noted = @($all | Where-Object { $_.Outcome -in 'Aplicado', 'Deshecho' -and $_.Message }).Count
    $lines = @(
        $(if ($rest.Count -gt 0) { "$($rest -join ', ')." } else { '' })
        Format-JuicerGuiOnClose $all $Undo
        $(if ($noted -gt 0) { "«Ver todo» dice algo más de $(if ($noted -eq 1) { 'uno' } else { $noted }) de ellos." } else { '' })
        $(if ($RestorePoint) { [string]$RestorePoint.Message } else { '' })
    )
    @{
        Title = $title; Text = (@($lines | Where-Object { $_ }) -join ' ')
        Errors = @($all | Where-Object { $_.Outcome -eq 'Error' } | ForEach-Object { "$($_.Title)$(if ($_.Message) { ": $($_.Message)" })" })
    }
}

# All the results, one by one, with what went wrong first: in a long list it would be anywhere.
function Format-JuicerGuiResults {
    param([object[]]$Results, $RestorePoint, [bool]$Undo)
    $sum = Get-JuicerGuiRunSummary $Results $RestorePoint $Undo
    $sorted = @($Results | Where-Object { $_.Outcome -eq 'Error' }) + @($Results | Where-Object { $_.Outcome -ne 'Error' })
    $paras = @(
        $(if ($sum) { $sum.Title } elseif (@($Results | Where-Object { $_ }).Count -gt 0) { 'Simulación: no se ha cambiado nada' } else { 'No había nada que cambiar' })
        $(if ($RestorePoint) { [string]$RestorePoint.Message } else { '' })
        Format-JuicerResultsText $sorted
        Format-JuicerGuiOnClose $Results $Undo
    )
    @($paras | Where-Object { $_ }) -join "`n`n"
}

# The card on Empezar with what the last run did. It stays until it is closed or the next one ends.
function Show-JuicerGuiHomeResult {
    $c = $script:Gui.C
    $last = $script:Gui.LastRun
    $c.HomeResult.Visibility = $(if ($last) { 'Visible' } else { 'Collapsed' })
    if (-not $last) { return }
    $c.HomeResult.BorderBrush = $(if ($last.Errors.Count -gt 0) { '#FF8A80' } else { '#4CC38A' })
    $c.HomeResultTitle.Text = $last.Title
    $c.HomeResultText.Text = $last.Text
    $c.HomeResultText.Visibility = $(if ($last.Text) { 'Visible' } else { 'Collapsed' })
    $c.HomeResultErrors.Text = @($last.Errors | ForEach-Object { "✗ $_" }) -join "`n"
    $c.HomeResultErrors.Visibility = $(if ($last.Errors.Count -gt 0) { 'Visible' } else { 'Collapsed' })
}

# Brief: a preference that went well is said in the status bar, so clicking three of them is not
# closing three messages. OnHome: the card on Empezar is in sight and says it, so there is no message
# unless something went wrong.
function Show-JuicerGuiResults {
    param([object[]]$Results, $RestorePoint, [switch]$Brief, [switch]$Undo, [switch]$OnHome)
    $all = @($Results | Where-Object { $_ })
    $bad = @($all | Where-Object { $_.Outcome -eq 'Error' }).Count -gt 0
    $simulated = @($all | Where-Object { $_.Outcome -eq 'Simulado' }).Count -gt 0
    $fine = @($all | Where-Object { $_.Outcome -notin 'Aplicado', 'Deshecho', 'YaEstaba' -or $_.Message }).Count -eq 0
    if ($Brief -and $fine -and $all.Count -gt 0) {
        # One that goes the other way undoes «X: no» and applies «X»: it is said once.
        Set-JuicerGuiStatus ('Hecho: ' + (@($all | ForEach-Object { ([string]$_.Title) -replace ': no$' } | Select-Object -Unique) -join ', ') + '.')
    } elseif (($all.Count -gt 0 -or $RestorePoint) -and ($bad -or $simulated -or -not $OnHome)) {
        Show-JuicerGuiMessage (Format-JuicerGuiResults $all $RestorePoint ([bool]$Undo)) $(if ($bad) { 'Warning' } else { 'Information' }) | Out-Null
    }
    Update-JuicerGuiExplorer $script:Gui.ExplorerPending $all
    Show-JuicerGuiExplorer
    # A preference does not ask: three of them would be three questions. The button in the bar is for all.
    if ($Brief) { return }
    if (@($all | Where-Object { $_.Outcome -in 'Aplicado', 'Deshecho', 'NoSeMantuvo' -and $_.Reboot -eq 'Explorador' }).Count -gt 0) { Invoke-JuicerGuiExplorer }
}

# --- What waits for the Explorer to start again ------------------------------------------

# Adds to Pending (by id) what these results leave for when the Explorer starts again, and takes out
# what has been put back as it was. «X» and «X!» are the two sides of one preference.
function Update-JuicerGuiExplorer {
    param([hashtable]$Pending, [object[]]$Results)
    $done = @($Results | Where-Object { $_ -and $_.Reboot -eq 'Explorador' -and $_.Outcome -in 'Aplicado', 'Deshecho' })
    foreach ($id in @($done | ForEach-Object { ([string]$_.Id).TrimEnd('!') } | Select-Object -Unique)) {
        if ($Pending.ContainsKey($id)) { $Pending.Remove($id) } else { $Pending[$id] = $true }
    }
}

# One button in the bar for all of them.
function Show-JuicerGuiExplorer {
    $b = $script:Gui.C.BtnExplorer
    $n = $script:Gui.ExplorerPending.Count
    if ($n -gt 0) { $b.Content = "Reiniciar el Explorador… ($(Format-JuicerCount $n 'cambio'))" }
    $b.Visibility = $(if ($n -gt 0) { 'Visible' } else { 'Collapsed' })
}

function Invoke-JuicerGuiExplorer {
    if (-not (Confirm-JuicerGui '¿Reinicio el Explorador ahora para ver los cambios? Se cerrarán las ventanas de carpetas.' -YesText 'Reiniciar el Explorador' -NoText 'Ahora no')) { return }
    Start-JuicerGuiTask 'Reiniciando el Explorador…' 'Explorer' @{} -Key 'explorador' -Done {
        param($r)
        if (-not $r.Back) { Show-JuicerGuiMessage $r.Help 'Warning' | Out-Null; return }
        $script:Gui.ExplorerPending = @{}
        Show-JuicerGuiExplorer
        Set-JuicerGuiStatus 'Explorador reiniciado.'
    }
}

# --- Actions -----------------------------------------------------------------------------

function Complete-JuicerGuiRun {
    param([hashtable]$R)
    # No restore point and something Extremo on the list: nothing has been applied yet. It had its turn
    # already, so with a yes it goes on now and not behind what was asked for later.
    if ($R.NeedsConfirm) {
        if (Confirm-JuicerGui $R.NeedsConfirm 'Warning' -YesText 'Seguir sin él') {
            Start-JuicerGuiTask 'Aplicando…' 'Run' $R.Arguments { param($x) Complete-JuicerGuiRun $x } -Dequeued
        } else {
            Set-JuicerGuiStatus 'No se ha aplicado nada.'
        }
        return
    }
    $script:Gui.Snapshot = Merge-JuicerGuiSnapshot $script:Gui.Snapshot $R.Snapshot
    Show-JuicerGuiTweaks
    Show-JuicerGuiUndo
    Update-JuicerGuiReboot $script:Gui.RebootIds $R.Results
    Show-JuicerGuiReboot
    # Preferences are not in the review: changing one is no reason to do it again. Nor for the card.
    if (-not $R.Only) {
        Update-JuicerGuiFindings $R.Results
        $done = Get-JuicerGuiRunSummary $R.Results $R.Rp ([bool]$R.Undo)
        if ($done) {
            $done.All = Format-JuicerGuiResults $R.Results $R.Rp ([bool]$R.Undo)
            $script:Gui.LastRun = $done
            Show-JuicerGuiHomeResult
        }
    }
    Show-JuicerGuiHome
    if ($null -ne $R.Pending) { Update-JuicerGuiPendingWatch $R.Pending }
    Show-JuicerGuiResults $R.Results $R.Rp -Brief:([bool]$R.Only) -Undo:([bool]$R.Undo) -OnHome:(-not $R.Only -and $script:Gui.C.Tabs.SelectedItem -eq $script:Gui.C.TabHome)
    # Quiet: it only redraws a card, and must not hold up what the user clicks next.
    if (Test-JuicerGuiReadyChanged $R.Results) { Start-JuicerGuiReady }
    # The rest of the catalog is read again when the clicks stop, once for all of them.
    if ($R.Snapshot.Partial) { Start-JuicerGuiLater }
    if ($script:Gui.DebloatLoaded -and @($R.Results | Where-Object { $_.Id -like 'app*' }).Count -gt 0) { Start-JuicerGuiDebloat }
    # An app that the Store no longer has will not come back however many times it is tried.
    if ($R.Undo) { Invoke-JuicerGuiForgetApp @(Get-JuicerGuiGoneApps $R.Results) }
}

# Whether what has just changed is something «Listo para jugar» looks at.
function Test-JuicerGuiReadyChanged {
    param([object[]]$Results)
    @($Results | Where-Object {
            $_ -and $_.Outcome -in 'Aplicado', 'Deshecho', 'NoSeMantuvo' -and [string]$_.Id -match '^(juegos\.|energia\.|audio\.|seguridad\.integridad|reparar\.|fps:)'
        }).Count -gt 0
}

# A full reading of the state 3 seconds from now; each call puts it off again.
function Start-JuicerGuiLater {
    $t = $script:Gui.LaterTimer
    if (-not $t) { return }
    $t.Stop()
    $t.Start()
}

# Each Extremo (level 3) tweak is confirmed on its own, with what it gains and costs;
# what the user refuses is dropped. Returns what is left.
function Select-JuicerGuiExtreme {
    param([object[]]$Tweaks)
    $tweaks = @($Tweaks)
    foreach ($t in @($tweaks | Where-Object { $_.Level -ge 3 })) {
        if (-not (Confirm-JuicerGui "EXTREMO: $($t.Title)`n`nGanas: $($t.Gain)`n`nPierdes: $($t.Cost)`n`n¿Aplicarlo?" 'Warning' -YesText 'Aplicar' -NoText 'No aplicarlo')) {
            $tweaks = @($tweaks | Where-Object { $_.Id -ne $t.Id })
        }
    }
    $tweaks
}

# The same for the apps of class Cuidado: something depends on them.
# Takes and returns app names.
function Select-JuicerGuiCarefulApps {
    param([string[]]$Names)
    $keep = @($Names)
    foreach ($n in @($Names)) {
        $app = Find-JuicerDebloatApp $n
        if ($app -and $app.Class -eq 'Cuidado') {
            if (-not (Confirm-JuicerGui "CON CUIDADO: quitar $($app.Title)`n`n$($app.What)`n`n¿Quitarla?" 'Warning' -YesText 'Quitar' -NoText 'No quitarla')) {
                $keep = @($keep | Where-Object { $_ -ne $n })
            }
        }
    }
    $keep
}

function Invoke-JuicerGuiApply {
    param([string[]]$Ids, [switch]$Simulate, [string[]]$FpsExes = @())
    $catalog = @(Get-JuicerCatalog)
    # Plus the «no» side of a preference («id!»), which a re-apply of what Windows undid can name.
    $tweaks = @($catalog | Where-Object { $Ids -contains $_.Id }) + @($Ids | Where-Object { $_ -like '*!' } | ForEach-Object { Resolve-JuicerJournalTweak $_ } | Where-Object { $_ })
    if ($tweaks.Count -eq 0 -and $FpsExes.Count -eq 0) { Show-JuicerGuiMessage 'No hay nada seleccionado que aplicar.' | Out-Null; return }
    if (-not $Simulate) {
        $tweaks = @(Select-JuicerGuiExtreme $tweaks)
        if ($tweaks.Count -eq 0 -and $FpsExes.Count -eq 0) { return }
        # All of them: the list scrolls.
        $items = @($tweaks) + @($FpsExes | ForEach-Object { @{ Title = "Volver a poner el límite de FPS de $_" } })
        $p = Format-JuicerPreviewLines $items -Max $items.Count
        $text = "$(if ($items.Count -eq 1) { 'Se aplicará 1 cambio' } else { "Se aplicarán $($items.Count) cambios" }):`n`n$($p.Lines -join "`n")"
        if ($p.Note) { $text += "`n`n$($p.Note)" }
        # One on its own may come from a finding or from «Listo para jugar», where nothing else says what it costs.
        # (An Extremo has just said it.)
        if ($items.Count -eq 1 -and $items[0].Level -lt 3 -and $items[0].Cost -and $items[0].Cost -notmatch '^Ninguno\.?\s*$') { $text += "`n`nQué cuesta: $($items[0].Cost)" }
        if (-not (Confirm-JuicerGui "$text`n`n¿Seguir?" -YesText 'Aplicar')) { return }
    }
    $verb = if ($Simulate) { 'Simulando…' } else { 'Aplicando…' }
    $do = @($tweaks | ForEach-Object { $_.Id })
    # The key: the same button twice while something else runs is once.
    $key = "$verb|" + ((@($do) + @($FpsExes) | Sort-Object) -join ',')
    Start-JuicerGuiTask $verb 'Run' @{ Ids = $do; Simulate = [bool]$Simulate; RestorePoint = [bool]$script:Gui.C.ChkRestorePoint.IsChecked; FpsExes = @($FpsExes) } { param($r) Complete-JuicerGuiRun $r } -Key $key
}

function Start-JuicerGuiAudit {
    param([switch]$Quiet)
    # Seen by the one under way too: it notes itself down when it ends (the Audit work).
    if (-not $Quiet) { $script:Gui.Sync.AuditAsked = $true }
    # Already running (the first review is quiet and may still be going): do not queue it twice.
    if ($script:Gui.AuditRunning) { if (-not $Quiet) { Set-JuicerGuiStatus 'La revisión del equipo ya está en marcha…' }; return }
    $script:Gui.AuditRunning = $true
    Show-JuicerGuiHome
    Start-JuicerGuiTask 'Revisando el equipo…' 'Audit' @{} {
        param($r)
        $asked = $r.Asked -or $script:Gui.Sync.AuditAsked
        $script:Gui.AuditRunning = $false
        $script:Gui.Sync.AuditAsked = $false
        $script:Gui.Findings = @($r.Findings)
        $script:Gui.AuditTrend = [string]$r.Trend
        Show-JuicerGuiAudit $script:Gui.Findings
        Show-JuicerGuiHome
        if ($asked) { Set-JuicerGuiStatus 'Diagnóstico terminado.' }
    } -Quiet:$Quiet -Failed { $script:Gui.AuditRunning = $false; $script:Gui.Sync.AuditAsked = $false; Show-JuicerGuiHome }
}

# «Probar mi conexión»: first who it contacts, and then the test. What it finds goes at the top of Equipo.
function Invoke-JuicerGuiConnection {
    if (-not (Confirm-JuicerGui "¿Probar tu conexión?`n`n$(Get-JuicerConnectionNotice)" -YesText 'Probar')) { return }
    Start-JuicerGuiTask 'Probando tu conexión…' 'Connection' @{} {
        param($r)
        $script:Gui.Connection = @{ Findings = @($r.Findings); At = (Get-Date) }
        Show-JuicerGuiAudit $script:Gui.Findings
        $script:Gui.C.AuditScroll.ScrollToTop()
        Set-JuicerGuiStatus 'Conexión probada: el resultado está arriba del todo en Equipo.'
    }
}

function Start-JuicerGuiReady {
    param([hashtable]$Arguments = @{})
    Start-JuicerGuiTask 'Revisando si todo está listo para jugar…' 'Ready' $Arguments {
        param($r)
        $script:Gui.ReadyLines = @($r.Ready)
        if ($r.Changes) { $script:Gui.Snapshot.Changes = $r.Changes; $script:Gui.ChangesPending = $false; Update-JuicerGuiTweakDetail }
        Show-JuicerGuiHome
    } -Quiet
}

function Start-JuicerGuiMeasure {
    param([bool]$Reset)
    Start-JuicerGuiTask 'Midiendo…' 'Measure' @{ Reset = $Reset } {
        param($r)
        $script:Gui.Measure = @($r.Findings)
        Show-JuicerGuiAudit $script:Gui.Findings
        Set-JuicerGuiStatus 'Medida hecha: está arriba del todo en Equipo.'
    }
}

function Start-JuicerGuiDebloat {
    $script:Gui.DebloatLoaded = $true
    # On failure the flag goes back, so selecting the tab again retries.
    Start-JuicerGuiTask 'Leyendo las apps instaladas…' 'Debloat' @{} {
        param($r)
        $script:Gui.Snapshot = Merge-JuicerGuiSnapshot $script:Gui.Snapshot $r.Snapshot
        Show-JuicerGuiDebloat $r.Apps
        Update-JuicerGuiFindings
    } -First -Quiet -Failed { $script:Gui.DebloatLoaded = $false }
}

# After a Run that failed: what it did before failing must show in the lists and in Deshacer.
# Later: nobody is waiting for it. Changes: also what each tweak would change (F5).
function Start-JuicerGuiSnapshotRefresh {
    param([switch]$Later, [switch]$Changes)
    $with = if ($Changes) { @{ Changes = $true } } else { @{} }
    Start-JuicerGuiTask 'Comprobando el estado…' 'Snapshot' $with {
        param($r)
        $script:Gui.Snapshot = Merge-JuicerGuiSnapshot $script:Gui.Snapshot $r.Snapshot
        if (@($r.Snapshot.Changes.Keys).Count -gt 0) { $script:Gui.ChangesPending = $false }
        Show-JuicerGuiTweaks
        Show-JuicerGuiUndo
        Update-JuicerGuiFindings
        Show-JuicerGuiHome
        # Asked for with F5; the rest are Win Juicer's own.
        if (@($r.Snapshot.Changes.Keys).Count -gt 0) { Set-JuicerGuiStatus 'Estado al día.' }
    } -First:(-not $Later) -Quiet -Key $(if ($Changes) { 'estado|todo' } else { 'estado' })
}

function Start-JuicerGuiInstalled {
    Start-JuicerGuiTask 'Preguntando a winget qué está instalado…' 'Installed' @{} {
        param($r)
        $script:Gui.Installed = $r.Installed
        $script:Gui.Winget = [bool]$r.Winget
        if (-not $r.Winget) { $script:Gui.C.InstallNote.Text = 'winget no está disponible: instala o actualiza «Instalador de aplicación» desde Microsoft Store.' }
        Show-JuicerGuiApps
        Set-JuicerGuiStatus 'Lista de programas al día: ✓ lo que ya tienes instalado.'
    } -First -Quiet
}

function Start-JuicerGuiFineTune {
    param([hashtable]$Arguments = @{})
    $script:Gui.FineLoaded = $true
    $change = Test-JuicerGuiMutating 'FineTune' $Arguments
    Start-JuicerGuiTask $(if ($change) { 'Guardando tu ajuste fino…' } else { 'Leyendo tu ajuste fino…' }) 'FineTune' $Arguments -First:(-not $change) -Quiet:(-not $change) -Failed { $script:Gui.FineLoaded = $false } -Done {
        param($r)
        $c = $script:Gui.C
        $c.FineGuidePanel.Children.Clear()
        foreach ($f in @($r.Guide)) { [void]$c.FineGuidePanel.Children.Add((New-JuicerFindingCard $f)) }
        if (@($r.Guide).Count -eq 0) { [void]$c.FineGuidePanel.Children.Add((New-JuicerUi TextBlock @{ Text = 'Para tus componentes no hay una receta que merezca la pena (portátil, o procesador sin margen).'; Foreground = '#9A9AA5'; TextWrapping = 'Wrap' })) }
        $c.FineCheckPanel.Children.Clear()
        foreach ($f in @($r.Check)) { [void]$c.FineCheckPanel.Children.Add((New-JuicerFindingCard $f)) }
        # What is being typed while it was read is not written over.
        $typed = ([string]$c.FineCpu.Text + [string]$c.FineGpu.Text).Trim()
        if ($r.Record -and (-not $r.Read -or -not $typed)) {
            $c.FineCpu.Text = [string]$r.Record.Cpu
            $c.FineGpu.Text = [string]$r.Record.Gpu
            foreach ($i in $c.FineGpuTool.Items) { if ([string]$i.Tag -eq [string]$r.Record.GpuTool) { $c.FineGpuTool.SelectedItem = $i } }
            $c.FineWatch.IsChecked = [bool]$r.Watch
        }
        Set-JuicerGuiStatus 'Ajuste fino al día.'
    }
}

function Start-JuicerGuiGames {
    $script:Gui.GamesLoaded = $true
    Start-JuicerGuiTask 'Buscando tus juegos…' 'Games' @{} -Failed { $script:Gui.GamesLoaded = $false } -Done {
        param($r)
        Show-JuicerGuiGames $r.Libraries
        Show-JuicerGuiLimiter $r.Limiter
        Show-JuicerGuiGallery $r.Games
        Show-JuicerGuiSafety $r.Safety
        Update-JuicerGuiPendingWatch $r.Pending
        Set-JuicerGuiUpkeep $r.Upkeep
        Show-JuicerGuiHome
        Start-JuicerGuiCovers
    } -First -Quiet
}

# The detected games with what each has, plus measured games that are in no
# launcher (only their .exe name is known), and the cover each already has
# on this PC.
function Get-JuicerGuiGameList {
    # Hidden ones come too (marked Hidden): the gallery decides whether to show them.
    $games = @(Get-JuicerGames -IncludeHidden)
    $hidden = @(Get-JuicerHiddenGameIds)
    $names = @($games | ForEach-Object { $_.ExeName })
    foreach ($exe in @(Get-JuicerUnlimitedGames) + @(Get-JuicerFpsLimits | ForEach-Object { $_.Exe })) {
        if (-not $exe -or $names -contains $exe) { continue }
        $names += $exe
        $games += @{ Id = "medido:$exe"; Name = [IO.Path]::GetFileNameWithoutExtension($exe); Launcher = 'Medido o limitado'; Dir = ''; Exe = $exe; ExeName = $exe; New = $false; Hidden = [bool]($hidden -contains "medido:$exe") }
    }
    foreach ($g in $games) {
        try { $g.Cover = Get-JuicerCover $g -NoDownload } catch { Write-JuicerLog "Sin portada de $($g.Name): $_" }
    }
    @(Get-JuicerGameStatus $games)
}

# Games that started failing after they were optimized (Update-JuicerGameSafety),
# for the cards above the gallery: the ones protected just now, and the ones
# that already failed before, if it was recent. The games' badges follow.
function Get-JuicerGuiSafety {
    param([object[]]$Games)
    $none = @{ Protected = @(); Warned = @() }
    $s = $null
    try { $s = Update-JuicerGameSafety $Games } catch { Write-JuicerLog "No se pudo revisar si algún juego falla: $_"; return $none }
    if (@($s.Protected).Count -gt 0) { [void](Get-JuicerGameStatus $Games) }
    $recent = (Get-Date).AddDays(-14)
    @{ Protected = @($s.Protected); Warned = @($s.Warned | Where-Object { [datetime]$_.Time -ge $recent }) }
}

function Show-JuicerGuiSafety {
    param([hashtable]$S)
    $p = $script:Gui.C.SafetyAlerts
    $p.Children.Clear()
    if (-not $S) { return }
    foreach ($x in @($S.Protected)) { [void]$p.Children.Add((New-JuicerGuiAlert '⚠' "$($x.Name) falló después de optimizarlo" (Format-JuicerSafeNote $x $x.Name))) }
    foreach ($x in @($S.Warned)) {
        $w = Format-JuicerSafetyWarning $x
        [void]$p.Children.Add((New-JuicerGuiAlert $(if ($x.Worse) { '⚠' } else { 'i' }) $w.Title $w.Detail))
    }
}

# A notice above the gallery: read if wanted, without weighing more than the games. Nothing in it has
# to be done now: what could be, Win Juicer has already done.
function New-JuicerGuiAlert {
    param([string]$Mark, [string]$Title, [string]$Detail)
    $border = New-JuicerUi Border @{ Background = '#1F1F25'; CornerRadius = '5'; Padding = '10,6'; Margin = '0,3' }
    $row = New-JuicerGuiRow @('22', '*')
    [void]$row.Children.Add((New-JuicerUi TextBlock @{ Text = $Mark; Foreground = $(if ($Mark -eq 'i') { '#9A9AA5' } else { '#F5B400' }) }))
    $text = New-JuicerUi StackPanel
    Set-JuicerGridColumn $text 1
    [void]$text.Children.Add((New-JuicerUi TextBlock @{ Text = $Title; TextWrapping = 'Wrap' }))
    if ($Detail) { [void]$text.Children.Add((New-JuicerUi TextBlock @{ Text = $Detail; TextWrapping = 'Wrap'; Foreground = '#9A9AA5'; FontSize = 12; Margin = '0,2,0,0'; MaxWidth = 900; HorizontalAlignment = 'Left' })) }
    [void]$row.Children.Add($text)
    $border.Child = $row
    $border
}

# The games with a frame pacer change waiting for them to close; while there
# are any, the window looks every few seconds (Test-JuicerGuiPendingClosed).
# Null: the list could not be read just now, so the one there was stays.
function Update-JuicerGuiPendingWatch {
    param([object[]]$Pending)
    if ($null -ne $Pending) { $script:Gui.Pending = @($Pending | Where-Object { $_ }) }
    $t = $script:Gui.PendingTimer
    if (-not $t) { return }
    if ($script:Gui.Pending.Count -gt 0) { $t.Start() } else { $t.Stop() }
}

function Test-JuicerGuiPendingClosed {
    if ($script:Gui.Task -or $script:Gui.Closing -or @($script:Gui.Pending).Count -eq 0) { return }
    $closed = @($script:Gui.Pending | Where-Object { -not (Test-JuicerGameRunning $_) })
    if ($closed.Count -eq 0) { return }
    $script:Gui.PendingTimer.Stop()
    Start-JuicerGuiTask "Aplicando el frame pacer de $($closed -join ', '), ya cerrado…" 'PacerPending' @{} { param($r) Complete-JuicerGuiPending $r } -Quiet
}

function Complete-JuicerGuiPending {
    param([hashtable]$R)
    Show-JuicerGuiGallery $R.Games
    Show-JuicerGuiLimiter $R.Limiter
    Show-JuicerGuiUndo
    $res = @($R.Results)
    # Refused too: with RivaTuner, a game that turned out to have an anti-cheat.
    $bad = @($res | Where-Object { $_.Outcome -in 'Error', 'NoAplica' })
    if ($bad.Count -gt 0) { Show-JuicerGuiMessage (@($bad | ForEach-Object { '{0}: {1}' -f $_.Title, $_.Message } | Select-Object -Unique) -join "`n") 'Warning' | Out-Null }
    # Taken away and set again (another engine) is set.
    $put = @($res | Where-Object { $_.Outcome -in 'Aplicado', 'YaEstaba' } | ForEach-Object { [string]$_.Title } | Select-Object -Unique)
    $gone = @($res | Where-Object { $_.Outcome -eq 'Deshecho' -and $put -notcontains $_.Title } | ForEach-Object { [string]$_.Title } | Select-Object -Unique)
    $did = @($(if ($put.Count -gt 0) { "Puesto: $($put -join '; ')." }), $(if ($gone.Count -gt 0) { "Quitado: $($gone -join '; ')." }) | Where-Object { $_ })
    if ($did.Count -gt 0) { Set-JuicerGuiStatus "Juego cerrado. $($did -join ' ')" }
    if ($script:Gui.Game) { Start-JuicerGuiGameRead }
    Update-JuicerGuiPendingWatch $R.Pending
}

# The gallery's sections: one per store, the big ones first, then the rest
# by name, and last the games added by hand and the ones only measured.
$script:GameStoreOrder = @('Steam', 'Epic Games', 'GOG', 'Xbox', 'EA', 'Ubisoft', 'Battle.net', 'Riot')
$script:GameStoreNames = @{ custom = 'Añadidos por ti'; 'Medido o limitado' = 'Otros' }

function Get-JuicerGuiGameGroups {
    param([object[]]$Games)
    $byStore = [ordered]@{}
    foreach ($g in @($Games)) {
        $k = [string]$g.Launcher
        if (-not $byStore.Contains($k)) { $byStore[$k] = New-Object System.Collections.ArrayList }
        [void]$byStore[$k].Add($g)
    }
    $rank = {
        param($k)
        $i = [array]::IndexOf($script:GameStoreOrder, $k)
        if ($i -ge 0) { $i } elseif ($script:GameStoreNames.Contains($k)) { 1000 } else { 100 }
    }
    $keys = @($byStore.Keys | Sort-Object @{ Expression = { & $rank $_ } }, @{ Expression = { $_ } })
    foreach ($k in $keys) {
        @{ Name = $(if ($script:GameStoreNames.Contains($k)) { $script:GameStoreNames[$k] } else { $k }); Games = @($byStore[$k] | Sort-Object { $_.Name }) }
    }
}

# A decoded image, small enough for a tile; null if it cannot be read. Each one is read and decoded
# once: the gallery is drawn again much more often than its covers change.
function New-JuicerGuiImage {
    param([string]$Path, [int]$DecodeWidth = 300)
    try {
        $cache = if ($script:Gui) { $script:Gui.ImageCache } else { $null }
        $key = "$Path|$DecodeWidth|$([IO.File]::GetLastWriteTimeUtc($Path).Ticks)"
        $bmp = if ($null -ne $cache) { $cache[$key] } else { $null }
        if (-not $bmp) {
            $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
            $bmp.BeginInit()
            $bmp.UriSource = New-Object System.Uri $Path
            $bmp.DecodePixelWidth = $DecodeWidth
            $bmp.CacheOption = 'OnLoad'
            $bmp.CreateOptions = 'IgnoreColorProfile'
            $bmp.EndInit()
            $bmp.Freeze()
            if ($null -ne $cache) { $cache[$key] = $bmp }
        }
        $img = New-Object System.Windows.Controls.Image
        $img.Source = $bmp
        $img
    } catch {
        Write-JuicerLog "Imagen ilegible ${Path}: $_"
        $null
    }
}

# The cover, full size; without one, a colour from the name with the game's icon or, without that
# either, its first letter. Not the name: it is written under the tile and beside the page's cover.
function New-JuicerGuiCoverVisual {
    param([hashtable]$Game, [double]$Width, [double]$Height)
    $cover = $script:Gui.Covers[$Game.Id]
    if (-not $cover) { $cover = $Game.Cover }
    if ($cover -and $cover.Kind -eq 'cover') {
        $img = New-JuicerGuiImage $cover.Path ([int](2 * $Width))
        if ($img) {
            $img.Stretch = 'UniformToFill'
            $img.Width = $Width
            $img.Height = $Height
            return $img
        }
    }
    $palette = @(@(58, 47, 107), @(31, 78, 95), @(91, 42, 60), @(45, 74, 43), @(74, 59, 30), @(35, 58, 107), @(82, 48, 82), @(43, 43, 64))
    $sum = 0
    foreach ($ch in ([string]$Game.Name).ToCharArray()) { $sum += [int]$ch }
    $rgb = $palette[$sum % $palette.Count]
    $color = ('System.Windows.Media.Color' -as [type])
    $grid = New-JuicerUi Grid @{ Width = $Width; Height = $Height }
    $grid.Background = New-Object System.Windows.Media.LinearGradientBrush ($color::FromRgb($rgb[0], $rgb[1], $rgb[2])), ($color::FromRgb([int]($rgb[0] / 3), [int]($rgb[1] / 3), [int]($rgb[2] / 3))), 90
    if ($cover -and $cover.Kind -eq 'icon') {
        $icon = New-JuicerGuiImage $cover.Path 128
        if ($icon) {
            $icon.Width = [Math]::Min(96, $Width / 2); $icon.Height = $icon.Width
            $icon.VerticalAlignment = 'Center'
            [void]$grid.Children.Add($icon)
            return $grid
        }
    }
    $name = ([string]$Game.Name).Trim()
    [void]$grid.Children.Add((New-JuicerUi TextBlock @{ Text = $(if ($name) { $name.Substring(0, 1).ToUpperInvariant() } else { '?' }); HorizontalAlignment = 'Center'; VerticalAlignment = 'Center'; FontWeight = 'SemiBold'; FontSize = $Width / 2.5; Foreground = '#E8E8E8' }))
    $grid
}

# Whether the gallery would look different with the new state of a game: what the tile, its tooltip,
# the sections and the count above them use.
function Test-JuicerTileChanged {
    param([hashtable]$Old, [hashtable]$New)
    if (-not $Old -or -not $New) { return $true }
    foreach ($k in 'Name', 'Exe', 'Launcher', 'Fps') { if ([string]$Old[$k] -cne [string]$New[$k]) { return $true } }
    foreach ($k in 'Safe', 'Waiting', 'New', 'Hidden') { if ([bool]$Old[$k] -ne [bool]$New[$k]) { return $true } }
    (Format-JuicerGameStatus $Old) -cne (Format-JuicerGameStatus $New)
}

function New-JuicerGuiTile {
    param([hashtable]$Game)
    $btn = New-Object System.Windows.Controls.Button
    $btn.Style = $script:Gui.Window.FindResource('Tile')
    $btn.Tag = $Game.Id
    Set-JuicerUiName $btn "$($Game.Name): $(Format-JuicerGameStatus $Game)"
    $btn.ToolTip = '{0}{1}{2}' -f $Game.Name, "`n", (Format-JuicerGameStatus $Game)
    $stack = New-JuicerUi StackPanel @{ Width = 150 }
    $frame = New-JuicerUi Grid @{ Width = 150; Height = 225; ClipToBounds = $true }
    [void]$frame.Children.Add((New-JuicerGuiCoverVisual $Game 150 225))
    $badge = $null
    if ($Game.Safe) { $badge = @('⚠ PROTEGIDO', '#FF8A80') }
    elseif ($Game.Waiting) { $badge = @('→ AL CERRARLO', '#F5B400') }
    elseif ($Game.Fps) { $badge = @(('✓ {0} FPS' -f $Game.Fps), '#4CC38A') }
    elseif ($Game.New) { $badge = @('NUEVO', '#F5B400') }
    if ($badge) {
        $b = New-JuicerUi Border @{ Background = '#E61B1B1F'; CornerRadius = '4'; Padding = '6,2'; Margin = '5'; HorizontalAlignment = 'Right'; VerticalAlignment = 'Top' }
        $b.Child = New-JuicerUi TextBlock @{ Text = $badge[0]; Foreground = $badge[1]; FontSize = 12; FontWeight = 'SemiBold' }
        [void]$frame.Children.Add($b)
    }
    [void]$stack.Children.Add($frame)
    [void]$stack.Children.Add((New-JuicerUi TextBlock @{ Text = $(if ($Game.Hidden) { "$($Game.Name) (oculto)" } else { $Game.Name }); TextTrimming = 'CharacterEllipsis'; Margin = '2,5,2,0'; FontSize = 12 }))
    $btn.Content = $stack
    $btn.Add_Click({ Open-JuicerGuiGame ([string]$this.Tag) })
    $script:Gui.Tiles[$Game.Id] = $frame
    $btn
}

function Show-JuicerGuiGallery {
    param([object[]]$Games)
    $c = $script:Gui.C
    $script:Gui.Games = @($Games)
    $script:Gui.Tiles = @{}
    $script:Gui.Sections = New-Object System.Collections.ArrayList
    $script:Gui.GalleryDirty = $false
    $c.GalleryPanel.Children.Clear()
    # Hidden games («no es un juego») stay in Gui.Games but only show when asked.
    $hiddenAll = @($Games | Where-Object { $_.Hidden })
    $all = @($Games | Where-Object { $script:Gui.ShowHidden -or -not $_.Hidden })
    if ($hiddenAll.Count -eq 0) { $script:Gui.ShowHidden = $false; $all = @($Games) }
    $c.BtnGamesShowHidden.Visibility = $(if ($hiddenAll.Count -gt 0) { 'Visible' } else { 'Collapsed' })
    $c.BtnGamesShowHidden.Content = $(if ($script:Gui.ShowHidden) { 'Volver a ocultarlos' } else { "Mostrar ocultos ($($hiddenAll.Count))" })
    $done = @($all | Where-Object { $_.Fps })
    $new = @($all | Where-Object { $_.New })
    $c.GamesNote.Text = if ($all.Count -eq 0 -and $hiddenAll.Count -gt 0) { 'Todos tus juegos están ocultos: pulsa «Mostrar ocultos» para verlos.' } elseif ($all.Count -eq 0) { 'No he encontrado juegos. Si tienes alguno, «Añadir un juego…» y elige su .exe.' } else {
        '{0} · {1}{2}. Pulsa un juego para ajustarlo, u «Optimizar todos».' -f (Format-JuicerCount $all.Count 'juego'), (Format-JuicerCount $done.Count 'optimizado'), $(if ($new.Count -gt 0) { ' · ' + (Format-JuicerCount $new.Count 'nuevo') } else { '' })
    }
    if ($script:Gui.ShowHidden -and $hiddenAll.Count -gt 0) { $c.GamesNote.Text += ' Los ocultos llevan «(oculto)»: ábrelos y pulsa «Volver a mostrar».' }
    foreach ($grp in @(Get-JuicerGuiGameGroups $all)) {
        $head = New-JuicerUi TextBlock @{ Text = ('{0}  ·  {1}' -f $grp.Name, @($grp.Games).Count); Foreground = '#F5B400'; FontWeight = 'SemiBold'; FontSize = 15; Margin = '9,12,4,2' }
        $wrap = New-JuicerUi WrapPanel
        $tiles = @()
        foreach ($g in @($grp.Games)) {
            $t = New-JuicerGuiTile $g
            $tiles += @{ Button = $t; Name = [string]$g.Name }
            [void]$wrap.Children.Add($t)
        }
        [void]$script:Gui.Sections.Add(@{ Head = $head; Wrap = $wrap; Tiles = $tiles })
        [void]$c.GalleryPanel.Children.Add($head)
        [void]$c.GalleryPanel.Children.Add($wrap)
    }
    Set-JuicerGuiGallerySearch
    Clear-JuicerGuiImages
}

# Lets go of the decoded images no game uses any more.
function Clear-JuicerGuiImages {
    if (-not $script:Gui.ImageCache) { return }
    $used = @{}
    foreach ($g in @($script:Gui.Games)) {
        foreach ($i in $g.Cover, $script:Gui.Covers[$g.Id]) { if ($i -and $i.Path) { $used[[string]$i.Path] = $true } }
    }
    foreach ($k in @($script:Gui.ImageCache.Keys)) { if (-not $used.ContainsKey(($k -split '\|')[0])) { $script:Gui.ImageCache.Remove($k) } }
}

# Filtering hides tiles instead of drawing them again: the covers stay decoded.
function Set-JuicerGuiGallerySearch {
    $c = $script:Gui.C
    $q = ([string]$c.GameSearch.Text).Trim()
    $shown = 0
    foreach ($sec in @($script:Gui.Sections)) {
        $any = $false
        foreach ($t in $sec.Tiles) {
            $show = Test-JuicerContains $t.Name $q
            $t.Button.Visibility = $(if ($show) { 'Visible' } else { 'Collapsed' })
            if ($show) { $any = $true; $shown++ }
        }
        $sec.Head.Visibility = $(if ($any) { 'Visible' } else { 'Collapsed' })
        $sec.Wrap.Visibility = $sec.Head.Visibility
    }
    # An empty gallery after typing says so, instead of looking broken.
    $none = $q -and $shown -eq 0 -and @($script:Gui.Sections).Count -gt 0
    $c.GameSearchNone.Text = $(if ($none) { "Ningún juego se llama «$q». Prueba con otra palabra (Esc la borra), o «Añadir un juego…» si no está." } else { '' })
    $c.GameSearchNone.Visibility = $(if ($none) { 'Visible' } else { 'Collapsed' })
}

# The games whose cover is to be looked for now: the ones without one, not looked for yet. Tried: id ->
# $true, looked for; 'local', only on this PC because there was no internet. Offline: that was a moment
# ago, so those can wait and the rest go in one go, without asking the internet.
function Get-JuicerGuiCoverTodo {
    param([object[]]$Games, [hashtable]$Covers, [hashtable]$Tried, [bool]$Offline)
    $todo = @($Games | Where-Object {
            $have = $Covers[$_.Id]
            -not ($have -and $have.Kind -eq 'cover') -and -not ($_.Cover -and $_.Cover.Kind -eq 'cover') -and
            (-not $Tried.ContainsKey($_.Id) -or ([string]$Tried[$_.Id] -eq 'local' -and -not $Offline))
        })
    if ($Offline) { $todo } else { $todo | Select-Object -First 10 }
}

# Covers from the internet or the games' icons, a few at a time so that
# what the user asks for meanwhile does not wait long.
function Start-JuicerGuiCovers {
    $off = [bool]($script:Gui.CoversOfflineUntil -and (Get-Date) -lt $script:Gui.CoversOfflineUntil)
    $todo = @(Get-JuicerGuiCoverTodo $script:Gui.Games $script:Gui.Covers $script:Gui.CoverTried $off)
    if ($todo.Count -eq 0) { return }
    foreach ($g in $todo) { $script:Gui.CoverTried[$g.Id] = $true }
    $list = @($todo | ForEach-Object { @{ Id = $_.Id; Name = $_.Name; Dir = $_.Dir; Exe = $_.Exe; Launcher = $_.Launcher } })
    Start-JuicerGuiTask 'Buscando portadas…' 'Covers' @{ Games = $list; NoDownload = $off } -Quiet { param($r) Complete-JuicerGuiCovers $r }
}

# Each batch is a session of its own, which does not know that the one before found no internet: the
# window remembers it for 5 minutes, or every batch would wait for the internet again. After that,
# opening Juegos or F5 looks for the ones that were left.
function Complete-JuicerGuiCovers {
    param([hashtable]$R)
    foreach ($k in @($R.Covers.Keys)) {
        $script:Gui.Covers[$k] = $R.Covers[$k]
        Update-JuicerGuiTileCover $k
    }
    $left = @($R.Unknown | Where-Object { $_ })
    foreach ($id in $left) { $script:Gui.CoverTried[$id] = 'local' }
    if ($R.NoDownload) { return }
    if ($R.Offline -or $left.Count -gt 0) { $script:Gui.CoversOfflineUntil = (Get-Date).AddMinutes(5) }
    Start-JuicerGuiCovers
}

function Update-JuicerGuiTileCover {
    param([string]$Id)
    $g = @($script:Gui.Games | Where-Object { $_.Id -eq $Id }) | Select-Object -First 1
    if (-not $g) { return }
    $frame = $script:Gui.Tiles[$Id]
    if ($frame) {
        $frame.Children.RemoveAt(0)
        $frame.Children.Insert(0, (New-JuicerGuiCoverVisual $g 150 225))
    }
    if ($script:Gui.Game -and $script:Gui.Game.Id -eq $Id) { $script:Gui.C.GameCover.Child = New-JuicerGuiCoverVisual $g 230 345 }
}

# --- One game's page ---------------------------------------------------------------------

# Everything the page shows, read in the background.
function Get-JuicerGuiGamePage {
    param([Parameter(Mandatory)][hashtable]$Game)
    $g = @(Get-JuicerGameStatus @($Game))[0]
    $exe = [string]$g.ExeName
    $m = $null
    try { $m = Get-JuicerPrimaryMonitor } catch { Write-JuicerLog "Sin monitor: $_" }
    $auto = $null
    try { $auto = Get-JuicerRecommendedFps $exe $m -Automatic } catch { Write-JuicerLog "Sin ritmo recomendado para ${exe}: $_" }
    $last = Get-JuicerPreviousFrameResult $exe
    # What the game's folder shows (kept, and looked at again only if the folder changed), before the notes that use it.
    try { [void](Update-JuicerGameTech $g) } catch { Write-JuicerLog "Sin carpeta de ${exe}: $_" }
    $reflex = $null
    try { $reflex = Get-JuicerReflexCapNoteHere $exe $m } catch { Write-JuicerLog "Sin nota de Reflex para ${exe}: $_" }
    $tips = @()
    try { $tips = @(Get-JuicerGameTipsHere $g) } catch { Write-JuicerLog "Sin consejos para ${exe}: $_" }
    $cover = $null
    try { $cover = Get-JuicerCover $g -NoDownload } catch { Write-JuicerLog "Sin portada de ${exe}: $_" }
    # The anti-cheat of the game (its folder, its name, the services of its launcher).
    $ac = ''
    try { $ac = Get-JuicerGameAntiCheat $(if ($g.Dir) { [string]$g.Dir } else { '' }) $exe } catch { Write-JuicerLog "Sin antitrampas de ${exe}: $_" }
    # What Win Juicer asks for against what the game gets, only when it has a pacer on it.
    $eff = $null
    if ($g.Fps) { try { $eff = Format-JuicerEffectiveCap (Get-JuicerEffectiveCap $exe -Requested ([int]$g.Fps) -Monitor $m) } catch { Write-JuicerLog "Sin ritmo efectivo de ${exe}: $_" } }
    $trend = $null
    try { $trend = Get-JuicerGameTrend $exe } catch { Write-JuicerLog "Sin las medidas anteriores de ${exe}: $_" }
    $introSeen = $true
    try { $introSeen = [bool](Read-JuicerUiPrefs).GameIntroSeen } catch { Write-JuicerLog "Sin preferencias de la ventana: $_" }
    @{
        Game = $g; Engine = (Get-JuicerFpsBackend); Priority = (Get-JuicerPacerPriority $exe); Manual = (Get-JuicerPacerFps $exe); ReflexNote = $reflex
        Auto = $(if ($auto) { @{ Fps = $auto.Fps; Why = $auto.Why; Calibrated = [bool]$auto.Calibrated; Formula = (Format-JuicerGuiCapFormula $auto $m) } } else { $null })
        Competitive = (Test-JuicerCompetitiveGame $exe); TwoGpus = ((Get-JuicerGpuCount) -ge 2)
        Last = $(if ($last) { @{ Date = $last.Date; AvgFps = $last.AvgFps; Low1 = $last.Low1; Steady = $last.Steady; JitterMs = $last.JitterMs; InputLatency = $last.InputLatency; Latency = $last.Latency } } else { $null })
        Chart = (Get-JuicerFrameChart $exe); Tips = $tips; Cover = $cover
        CalAge = $(if ($g.CalFps -and $g.CalState -eq 'Activa') { Get-JuicerCalibrationAge $g.CalDate $g.CalFps -Changes @($g.CalChanges) } elseif ($g.CalFps -and $g.CalState -eq 'OtroMonitor') { @{ Sentence = 'Calibración de otro monitor o modo: no se usa ahora.' } } else { $null })
        MeasureWarn = (Get-JuicerFrameGenMeasureWarning $exe)
        Running = (Test-JuicerGameRunning $exe); Safe = (Get-JuicerGameSafe $exe); Minimal = [bool]$g.Minimal
        AntiCheat = $ac; AntiCheatNote = (Get-JuicerAntiCheatNote $ac (Get-JuicerFpsBackend))
        Effective = $eff; Applied = (Format-JuicerPacerApplied $exe)
        IntroSeen = $introSeen; Trend = $trend
    }
}

function Open-JuicerGuiGame {
    param([string]$Id)
    $g = @($script:Gui.Games | Where-Object { $_.Id -eq $Id }) | Select-Object -First 1
    if (-not $g) { return }
    $c = $script:Gui.C
    $script:Gui.Game = $g
    $c.GameTitle.Text = $g.Name
    $c.GameStatus.Text = 'Leyendo…'
    $c.GameExe.Text = $g.Exe
    $c.GameCover.Child = New-JuicerGuiCoverVisual $g 230 345
    $c.GameMeasurePanel.Children.Clear()
    $c.GameTipsPanel.Children.Clear()
    # The chart on screen would be the one of the game before.
    $script:Gui.Page = $null
    $c.GameTrendBox.Visibility = 'Collapsed'
    $c.GameTrendText.Text = ''
    Disable-JuicerGuiGameControls
    $c.GalleryPage.Visibility = 'Collapsed'
    $c.GamePage.Visibility = 'Visible'
    Start-JuicerGuiGameRead
}

# Off until the game is read: they still show the state of the one before, and a click on them would
# do to this one the opposite of what is seen.
function Disable-JuicerGuiGameControls {
    foreach ($n in 'GamePacerOn', 'GamePacerBox', 'GameGpuOn', 'GamePrioOn') { $script:Gui.C[$n].IsEnabled = $false }
    Set-JuicerGuiButton 'BtnGameCalibrate' $false 'Todavía no se ha leído este juego.'
}

# Reads the game on screen and draws its page. Only the last one opened, if several are waiting; and
# behind what was clicked before, so it shows how that left it.
function Start-JuicerGuiGameRead {
    $g = $script:Gui.Game
    if (-not $g) { return }
    # A copy: the background work fills in its state, and the window reads the original.
    Start-JuicerGuiTask "Leyendo $($g.Name)…" 'GamePage' @{ Game = $g.Clone() } { param($r) Show-JuicerGuiGamePage $r.Page } -First -Quiet -Key 'gamepage' -Failed {
        $script:Gui.C.GameStatus.Text = 'No se ha podido leer este juego: vuelve a la galería y ábrelo otra vez.'
        Disable-JuicerGuiGameControls
    }
}

function Close-JuicerGuiGame {
    $c = $script:Gui.C
    $c.GamePage.Visibility = 'Collapsed'
    $c.GalleryPage.Visibility = 'Visible'
    $script:Gui.Game = $null
    # Drawn again only if something to be seen has changed, and where it was, not from the top.
    if ($script:Gui.GalleryDirty) {
        $at = $c.GalleryScroll.VerticalOffset
        Show-JuicerGuiGallery $script:Gui.Games
        Show-JuicerGuiHome
        $c.GalleryScroll.UpdateLayout()
        $c.GalleryScroll.ScrollToVerticalOffset($at)
    }
}

function Format-JuicerGuiStore {
    param([string]$Launcher)
    if ($script:GameStoreNames.Contains($Launcher)) { $script:GameStoreNames[$Launcher] } else { $Launcher }
}

# Whether the page of this game is the one on screen. Work finishes after
# the user may have gone back to the gallery, or opened another game.
function Test-JuicerGuiGameShown {
    param([string]$Id)
    [bool]($script:Gui.C.GamePage.Visibility -eq 'Visible' -and $script:Gui.Game -and $script:Gui.Game.Id -eq $Id)
}

# The one-time explainer on the game page: one sentence for each idea, and no arithmetic (that is in
# «¿Por qué este número?»).
$script:GameIntroText = "Antes de empezar, tres cosas:`n· Con VRR (G-SYNC o FreeSync), tu monitor cambia sus Hz al ritmo del juego: ni cortes ni esperas mientras el juego no pase de los Hz.`n· Para que no pase, el frame pacer le pone un tope de FPS constante; así, además, los fotogramas llegan parejos y con menos latencia.`n· Cuánto es ese tope depende de tu pantalla: te lo cuenta «¿Por qué este número?», más abajo."

# The arithmetic behind the automatic rate, only where it is what set it: variable refresh, nothing
# calibrated or measured, and NVIDIA's figure for that top. '' for any other rate.
function Format-JuicerGuiCapFormula {
    param([hashtable]$Cap, [hashtable]$Monitor)
    if (-not $Cap -or -not $Monitor -or $Cap.Calibrated -or [string]$Cap.Use -notin 'VRR', 'EstroboSync') { return '' }
    $hz = [int]$Monitor.Display.Hz
    $top = Get-JuicerVrrTop $Monitor
    if ($top -gt 0 -and $top -lt $hz) { $hz = $top }
    if ($hz -le 0 -or [int]$Cap.Fps -ne (Get-JuicerVrrCap $hz)) { return '' }
    "La cuenta es Hz − Hz²/3600, redondeada hacia abajo: con $hz Hz, $($Cap.Fps) FPS. Justo en los $hz, con la V-Sync activada un fotograma adelantado tendría que esperar, y la frecuencia variable podría salirse de su rango."
}

# Whether more clicks on this game's controls are waiting their turn.
function Test-JuicerGuiGameWaiting {
    param([Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.ArrayList]$Queue, [string]$Id)
    @($Queue | Where-Object { $_.Work -eq 'GameAction' -and $_.Arguments -and [string]$_.Arguments.Game.Id -eq $Id }).Count -gt 0
}

# What waits for a game carries a copy of it from when it was clicked: with another .exe chosen
# meanwhile, it is for the new one.
function Update-JuicerGuiQueuedGame {
    param([Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.ArrayList]$Queue, [Parameter(Mandatory)][hashtable]$Game)
    foreach ($q in $Queue) {
        if (-not $q.Arguments) { continue }
        foreach ($g in @(@($q.Arguments.Game) + @($q.Arguments.Games) | Where-Object { $_ -is [hashtable] -and [string]$_.Id -eq [string]$Game.Id })) {
            $g.Exe = $Game.Exe
            $g.ExeName = $Game.ExeName
        }
    }
}

function Show-JuicerGuiGamePage {
    param([hashtable]$P)
    if (-not $P -or -not $P.Game) { return }
    $c = $script:Gui.C
    $g = $P.Game
    # The gallery shows the new state when going back to it.
    for ($i = 0; $i -lt @($script:Gui.Games).Count; $i++) {
        $old = $script:Gui.Games[$i]
        if ($old.Id -ne $g.Id) { continue }
        if (Test-JuicerTileChanged $old $g) { $script:Gui.GalleryDirty = $true }
        $had = $script:Gui.Covers[$g.Id]
        if (-not $had) { $had = $old.Cover }
        if ($P.Cover -and (-not $had -or $had.Path -ne $P.Cover.Path)) { $script:Gui.GalleryDirty = $true }
        $script:Gui.Games[$i] = $g
    }
    if ($P.Cover) { $script:Gui.Covers[$g.Id] = $P.Cover }
    # A page that is no longer on screen only updates the gallery.
    if (-not (Test-JuicerGuiGameShown $g.Id)) { return }
    $script:Gui.Game = $g
    # With more clicks of this page waiting, the controls stay as they were left: drawing them now
    # would undo on screen what is about to be done. The last one draws them.
    if (Test-JuicerGuiGameWaiting $script:Gui.Queue ([string]$g.Id)) { return }
    # «Verificar» is for the game that was just calibrated.
    $c.BtnGameVerify.Visibility = $(if ($script:Gui.Verify -and $script:Gui.Verify.GameId -eq $g.Id) { 'Visible' } else { 'Collapsed' })
    $script:Gui.Page = $P
    $c.GameTitle.Text = $g.Name
    $c.GameStatus.Text = '{0} · {1}' -f (Format-JuicerGuiStore $g.Launcher), (Format-JuicerGameStatus $g)
    $c.GameExe.Text = $g.Exe
    $c.GameExe.ToolTip = $g.Exe
    $c.BtnGameHide.Content = $(if ($g.Hidden) { 'Volver a mostrar' } else { 'No es un juego: ocultar' })
    $c.GameCalibAge.Text = $(if ($P.CalAge) { $P.CalAge.Sentence } else { '' })
    $c.GameCalibAge.Visibility = $(if ($P.CalAge) { 'Visible' } else { 'Collapsed' })
    $c.GameCover.Child = New-JuicerGuiCoverVisual $g 230 345
    $engine = [bool]$P.Engine
    # A program many others run with (Java): no pace and no priority, which would reach all of them.
    # What an older version may have put can still be taken off.
    $shared = Test-JuicerSharedExe ([string]$g.ExeName)
    # RivaTuner gets into the game, and an anti-cheat may take that for a cheat: the limiter refuses it,
    # so the page does not offer it either. What it already has can still be taken off.
    $cheat = $P.Engine -eq 'rtss' -and [bool]$P.AntiCheat
    $noPace = $shared -or $cheat
    $script:Gui.SettingPage = $true
    try {
        $c.GamePacerOn.IsChecked = [bool]$g.Fps
        $c.GamePacerOn.IsEnabled = $engine -and (-not $noPace -or [bool]$g.Fps)
        $c.GamePacerOn.ToolTip = $(if ($cheat -and -not $g.Fps) { "Tiene antitrampas ($($P.AntiCheat)): RivaTuner se inyecta en el juego y podría darte problemas." } else { $null })
        $c.GamePacerBox.IsEnabled = $engine -and -not $noPace
        Set-JuicerGuiButton 'BtnGameCalibrate' ($engine -and -not $noPace) $(if ($shared) { 'No se le puede poner un ritmo: su .exe lo usan también otros programas.' } elseif ($cheat) { "No se le pone un ritmo: tiene antitrampas ($($P.AntiCheat)) y RivaTuner se inyecta en el juego." } else { 'Sin un motor para el frame pacer no hay ritmo que calibrar: instala RivaTuner, que es gratis.' })
        # Calibrating puts the pacer on a game that has none, so it is not true of that one that nothing changes.
        $c.GameCalNote.Text = 'Calibrar mide y te propone el ritmo que tu PC sostiene de verdad. ' + $(if ($g.Fps -or -not $engine -or $noPace) { 'Hasta que aceptes, no se cambia nada.' } else { 'Este juego aún no tiene frame pacer: calibrar se lo pone.' })
        $c.BtnGameInstallRtss.Visibility = $(if ($engine -or $shared) { 'Collapsed' } else { 'Visible' })
        $c.GamePacerNote.Text = if ($shared) {
            Get-JuicerSharedExeNote ([string]$g.ExeName)
        } elseif (-not $engine) {
            'Para marcar el ritmo hace falta una gráfica NVIDIA o RivaTuner Statistics Server, que es gratis: instálalo, ábrelo y deja activado «Start with Windows», porque sólo marca el ritmo mientras está abierto. Después, vuelve aquí.'
        } elseif ($g.Fps) {
            ('Activo: {0} FPS, un fotograma cada {1:N2} ms. Se aplica solo cada vez que abres el juego, {2}.' -f $g.Fps, (1000 / $g.Fps), $(if ($P.Engine -eq 'rtss') { 'con el enganche de RivaTuner, mientras esté abierto' } else { 'desde el driver, sin inyectar nada en él' })) + $(if ($P.Minimal) { ' Modo prudente: sólo el límite.' } else { '' }) + $(if ($P.ReflexNote) { " $($P.ReflexNote)" } else { '' }) + $(if ($P.AntiCheatNote -and $P.Engine -ne 'rtss') { " $($P.AntiCheatNote)" } else { '' })
        } elseif ($cheat) {
            'No disponible con RivaTuner en este juego, por su antitrampas: usa el límite de FPS del propio juego.'
        } else {
            'Desactivado. Actívalo para tener frametimes estables y menos latencia, a la medida de tu monitor.'
        }
        $c.GamePrudent.IsChecked = [bool]$P.Minimal
        $c.GameFluidez.IsChecked = $P.Priority -ne 'Latencia'
        $c.GameLatencia.IsChecked = $P.Priority -eq 'Latencia'
        $c.GameLatenciaNote.Text = 'Para juegos competitivos. Al calibrar, si tu PC da para el doble de tus Hz o más, sube ahí: cada fotograma llega antes a la pantalla.' + $(if ($P.Competitive) { ' Recomendado para este juego.' } else { '' })
        $c.GameRateAutoText.Text = if ($P.Auto) { 'Automático: {0} FPS{1}' -f $P.Auto.Fps, $(if ($P.Auto.Calibrated) { ', calibrado para tu PC' } else { ', para tu pantalla' }) } else { 'Automático, para tu pantalla' }
        $c.GameRateAutoText.ToolTip = $(if ($P.Auto) { New-JuicerTip @($P.Auto.Why) } else { $null })
        # The same «why» open to read, behind a button: a tooltip is easy to miss.
        $c.GameWhyText.Text = $(if ($P.Auto) { ([string]$P.Auto.Why + ' ' + [string]$P.Auto.Formula).Trim() } else { '' })
        $c.GameWhyText.Visibility = 'Collapsed'
        $c.BtnGameWhy.Visibility = $(if ($P.Auto) { 'Visible' } else { 'Collapsed' })
        $c.GameRateAuto.IsChecked = [int]$P.Manual -le 0
        $c.GameRateManual.IsChecked = [int]$P.Manual -gt 0
        $c.GameFps.Text = $(if ([int]$P.Manual -gt 0) { [string]$P.Manual } else { '' })
        Show-JuicerGuiFpsHint
        $rooted = [IO.Path]::IsPathRooted([string]$g.Exe)
        $c.GameGpuOn.IsChecked = [bool]$g.Gpu
        $c.GameGpuOn.IsEnabled = $rooted -and ($P.TwoGpus -or $g.Gpu)
        # Off, it says why next to it: a greyed box alone explains nothing.
        $c.GameGpuOn.Content = 'Usar siempre la gráfica potente' + $(if (-not ($P.TwoGpus -or $g.Gpu)) { ' (sólo hace falta con dos gráficas; tienes una)' } elseif (-not $rooted) { ' (elige antes su .exe con «Cambiar .exe…»)' } else { '' })
        $c.GameGpuOn.ToolTip = $(if ($P.TwoGpus) { 'En equipos con gráfica integrada y dedicada, que el juego no arranque en la integrada' } else { 'Sólo tienes una gráfica: no hace falta' })
        $c.GamePrioOn.IsChecked = [bool]$g.Priority
        $c.GamePrioOn.IsEnabled = -not $shared -or [bool]$g.Priority
    } finally {
        $script:Gui.SettingPage = $false
    }
    # What the user should know before touching anything: the game is open
    # (changes wait for it), Win Juicer protected it, or RivaTuner and an anti-cheat.
    $notes = @()
    if ($P.Safe) { $notes += Format-JuicerSafeNote $P.Safe $g.Name }
    if ($P.Running) { $notes += 'El juego está abierto: lo que cambies del frame pacer se aplicará al cerrarlo, si esta ventana sigue abierta. Win Juicer no toca el perfil de un juego en marcha, para que no se congele.' }
    elseif ($g.Waiting) { $notes += 'Hay un cambio del frame pacer esperando: se aplica en unos segundos.' }
    $script:Gui.GameMeasureWarn = [string]$P.MeasureWarn
    if ($P.MeasureWarn) { $notes += $P.MeasureWarn }
    if ($P.Engine -eq 'rtss' -and $P.AntiCheatNote) { $notes += $P.AntiCheatNote }
    # What holds the rate under what is asked, and what was put in the game.
    $c.GameEffectiveText.Text = [string]$P.Effective
    $c.GameEffectiveText.Visibility = $(if ($P.Effective) { 'Visible' } else { 'Collapsed' })
    $c.GameAppliedText.Text = [string]$P.Applied
    $c.GameAppliedText.Visibility = $(if ($P.Applied) { 'Visible' } else { 'Collapsed' })
    # Said once: what VRR is and what the pacer does. Dismissed for good.
    $c.GameIntroText.Text = $script:GameIntroText
    $c.GameIntro.Visibility = $(if ($P.IntroSeen) { 'Collapsed' } else { 'Visible' })
    $c.GameNoticeText.Text = $notes -join "`n`n"
    $c.GameNotice.Visibility = $(if ($notes.Count -gt 0) { 'Visible' } else { 'Collapsed' })
    $c.GameMeasurePanel.Children.Clear()
    if ($P.Last) {
        $l = $P.Last
        $when = [string]$l.Date
        try { $when = ([datetime]$l.Date).ToString('g') } catch { Write-Verbose "Fecha ilegible: $when" }
        $detail = @()
        if ($null -ne $l.Steady) { $detail += 'Ritmo: el {0} % de los fotogramas en su sitio; de uno al siguiente cambian {1:N2} ms.' -f $l.Steady, $l.JitterMs }
        if ($null -ne $l.InputLatency) { $detail += 'De ratón o teclado a pantalla: {0:N1} ms.' -f $l.InputLatency } elseif ($null -ne $l.Latency) { $detail += 'Latencia hasta pantalla: {0:N1} ms de media.' -f $l.Latency }
        $card = New-JuicerFinding 'Medida' 'Info' ('Tu última medida ({0}): media {1:N0} FPS · 1 % bajo {2:N0}' -f $when, $l.AvgFps, $l.Low1) ($detail -join ' ')
        if ($P.Chart) { $card.Chart = $P.Chart }
        [void]$c.GameMeasurePanel.Children.Add((New-JuicerFindingCard $card))
    }
    Show-JuicerGuiTrend
    $c.GameTipsPanel.Children.Clear()
    foreach ($f in @($P.Tips)) { [void]$c.GameTipsPanel.Children.Add((New-JuicerFindingCard $f)) }
}

# What each control of the page is about: with two clicks on the same one waiting, only the last counts.
# «Optimizar», «Quitar», the .exe and hiding it have none: each one is done, in its order.
$script:GameActionAbout = @{
    PacerOn = 'pacer'; PacerOff = 'pacer'; Prioridad = 'prioridad'; Fps = 'fps'; Prudente = 'prudente'
    GpuOn = 'gpu'; GpuOff = 'gpu'; PrioOn = 'prio'; PrioOff = 'prio'
}

# What the status bar says after something done on the page of a game: what has happened to it, and
# not what was asked for. Pure. Engine: with RivaTuner, the pace is only there while it is open.
function Format-JuicerGuiGameDone {
    param([string]$Action, [object[]]$Results, [string]$Engine = '')
    $res = @($Results | Where-Object { $_ })
    $good = @($res | Where-Object { $_.Outcome -in 'Aplicado', 'YaEstaba', 'Deshecho' })
    $wait = @($res | Where-Object { $_.Outcome -eq 'Pendiente' })
    $bad = @($res | Where-Object { $_.Outcome -in 'Error', 'NoAplica', 'NoSeMantuvo' })
    if ($bad.Count -gt 0) {
        $say = if ($good.Count + $wait.Count -gt 0) { 'Hecho sólo en parte.' }
        elseif ($bad[0].Outcome -eq 'NoAplica') { 'No se ha cambiado nada.' }
        elseif ($bad[0].Outcome -eq 'NoSeMantuvo') { 'El cambio no se ha quedado puesto.' }
        else { 'No se ha podido.' }
        return "$say $($bad[0].Message)".Trim()
    }
    if ($wait.Count -gt 0) {
        # The other thing that changing the priority does, which nobody sees while the game is open.
        $lost = $(if (@($wait | Where-Object { [string]$_.Message -like '*Se ha borrado su calibración*' }).Count -gt 0) { ' Se ha borrado su calibración: vuelve a calibrar.' } else { '' })
        return "El juego está abierto: $(if ($Action -in 'Quitar', 'PacerOff') { 'el frame pacer se quitará' } else { 'el cambio se aplicará' }) al cerrarlo, si esta ventana sigue abierta.$lost"
    }
    $off = @{
        Quitar = 'Quitado lo que Win Juicer puso en este juego.'; PacerOff = 'Frame pacer quitado de este juego.'
        GpuOff = 'Quitado: la gráfica de este juego vuelve a como estaba.'; PrioOff = 'Quitado: la prioridad de este juego vuelve a como estaba.'
    }
    if ($off[$Action]) { return $(if ($good.Count -gt 0) { $off[$Action] } elseif ($Action -eq 'PacerOff') { 'Este juego no tiene frame pacer.' } else { 'Ya no hay nada de Win Juicer que quitar.' }) }
    $kept = @{ Ocultar = 'Oculto: está en «Mostrar ocultos», en Juegos.'; Mostrar = 'Este juego vuelve a salir en Juegos.'; Exe = 'Guardado: Win Juicer usará ese .exe para este juego.' }
    if ($kept[$Action]) { return $kept[$Action] }
    # A choice about the pace, in a game without one: it is only noted down.
    if ($good.Count -eq 0) { return 'Guardado: se usará cuando se le ponga un ritmo a este juego.' }
    $open = $(if ($Engine -eq 'rtss' -and $Action -in 'Optimizar', 'PacerOn', 'Prioridad', 'Fps', 'Prudente') { ', con RivaTuner abierto' } else { '' })
    "$(if (@($good | Where-Object { $_.Outcome -ne 'YaEstaba' }).Count -gt 0) { 'Hecho' } else { 'Ya estaba así' }): se aplica solo cada vez que abras el juego$open."
}

# The same after something done to several games. Did, Same and None: how it starts when something has
# changed, when it was already so, and what is said when there was nothing to do.
function Format-JuicerGuiGamesDone {
    param([object[]]$Results, [string]$Did, [string]$Same, [string]$None)
    $res = @($Results | Where-Object { $_ })
    if ($res.Count -eq 0) { return $None }
    $new = @($res | Where-Object { $_.Outcome -in 'Aplicado', 'Deshecho' }).Count
    $already = @($res | Where-Object { $_.Outcome -eq 'YaEstaba' }).Count
    $wait = @($res | Where-Object { $_.Outcome -eq 'Pendiente' }).Count
    $bad = @($res | Where-Object { $_.Outcome -in 'Error', 'NoAplica', 'NoSeMantuvo' })
    $say = @()
    if ($new -gt 0) { $say += "$Did ($(Format-JuicerCount $new 'cambio')): se aplica solo cada vez que abras esos juegos." }
    elseif ($already -gt 0) { $say += "${Same}: se aplica solo cada vez que abras esos juegos." }
    if ($wait -gt 0) { $say += "$(Format-JuicerCount $wait 'juego abierto' 'juegos abiertos'): el cambio se aplicará al cerrar$(if ($wait -eq 1) { 'lo' } else { 'los' }), si esta ventana sigue abierta." }
    if ($bad.Count -gt 0) {
        # One reason for all of them can be said here; several were in the message.
        $why = @($bad | ForEach-Object { [string]$_.Message } | Where-Object { $_ } | Select-Object -Unique)
        $say += $(if ($say.Count -eq 0) { 'No se ha cambiado nada.' } else { "$(Format-JuicerCount $bad.Count 'cambio no se ha hecho' 'cambios no se han hecho')." }) + $(if ($why.Count -eq 1) { " $($why[0])" } else { '' })
    }
    $say -join ' '
}

function Start-JuicerGuiGameAction {
    param([string]$Action, $Value)
    $g = $script:Gui.Game
    if (-not $g) { return }
    if (Test-JuicerGuiRepeated $script:Gui.Queue ([string]$g.Id) $Action $Value -Running $script:Gui.Task) { return }
    $about = $script:GameActionAbout[$Action]
    $key = if ($about) { "game|$($g.Id)|$about" } else { '' }
    $say = @{ Optimizar = 'Optimizando'; Quitar = 'Quitando lo de Win Juicer de'; Exe = 'Cambiando el .exe de'; Ocultar = 'Ocultando'; Mostrar = 'Mostrando' }[$Action]
    if (-not $say) { $say = 'Ajustando' }
    # Failed: the control must not stay as it was clicked.
    Start-JuicerGuiTask "$say $($g.Name)…" 'GameAction' @{ Game = $g.Clone(); Action = $Action; Value = $Value } -First -Key $key -Failed { Start-JuicerGuiGameRead } -Done {
        param($r)
        Update-JuicerGuiQueuedGame $script:Gui.Queue $r.Page.Game
        Show-JuicerGuiGamePage $r.Page
        # Hidden just now: back to the gallery, where it no longer is (unless the hidden are shown).
        if ($r.Page.Game.Hidden -and -not $script:Gui.ShowHidden -and (Test-JuicerGuiGameShown $r.Page.Game.Id)) { Close-JuicerGuiGame }
        # NoSeMantuvo: the driver took the value and did not keep it. A message
        # on a result that went through (NVIDIA's own cap lowered the rate) is
        # shown too: what was asked is not what was set.
        $bad = @($r.Results | Where-Object { $_.Outcome -in 'Error', 'NoAplica', 'NoSeMantuvo' -or ($_.Outcome -in 'Aplicado', 'YaEstaba' -and $_.Message) })
        # What was put in the game, in plain words, after the changes that set the pacer.
        $did = $(if ($r.Applied) { "`n`n$($r.Applied)" } else { '' })
        if ($bad.Count -gt 0) { Show-JuicerGuiMessage ((@($bad | ForEach-Object { '{0}: {1}' -f $_.Title, $_.Message } | Select-Object -Unique) -join "`n") + $did) 'Warning' | Out-Null }
        elseif ($did) { Show-JuicerGuiMessage $r.Applied | Out-Null }
        Show-JuicerGuiUndo
        Show-JuicerGuiHome
        Update-JuicerGuiPendingWatch $r.Pending
        Set-JuicerGuiStatus (Format-JuicerGuiGameDone $r.Action $r.Results ([string]$r.Page.Engine))
    }
}

# A rate that is written and not in force yet says so: neither typing it nor choosing «Elegido por mí»
# applies anything.
function Show-JuicerGuiFpsHint {
    $c = $script:Gui.C
    $now = if ($script:Gui.Page) { [int]$script:Gui.Page.Manual } else { 0 }
    $typed = ([string]$c.GameFps.Text).Trim()
    $waits = if ($typed) { $typed -cne [string]$now } else { [bool]$c.GameRateManual.IsChecked }
    $c.GameFpsHint.Visibility = $(if ($waits) { 'Visible' } else { 'Collapsed' })
}

# The question before measuring or calibrating. Page is what the page of that game shows: without a
# frame pacer on it, calibrating puts one, and that is said.
function Format-JuicerGuiMeasureQuestion {
    param([string]$Name, [string]$Work, [int]$Seconds, [hashtable]$Page, [string]$Warning)
    $tail = 'Win Juicer te avisará al terminar.'
    if ($Work -eq 'GameCalibrate' -and $Page -and -not $Page.Game.Fps) {
        $to = if ([int]$Page.Manual -gt 0) { [int]$Page.Manual } elseif ($Page.Auto) { [int]$Page.Auto.Fps } else { 0 }
        $tail = "Este juego aún no tiene frame pacer: se le pondrá$(if ($to -gt 0) { " a $to FPS" }) ahora (si está abierto, al cerrarlo), y se puede quitar cuando quieras. Al terminar, Win Juicer te propondrá un ritmo, que no se cambia hasta que aceptes."
    } elseif ($Work -eq 'GameCalibrate') {
        $tail = 'Win Juicer te propondrá un ritmo y no cambiará nada hasta que aceptes.'
    }
    $what = if ($Work -eq 'GameCalibrate') { 'calibrar' } else { 'medir' }
    $steps = "1. Ten el juego abierto, ya jugando, en tu escena más exigente y habitual (no un menú) y sin Alt-Tab durante toda la medida.`n2. Pulsa «Empezar» y vuelve al juego antes de 10 segundos.`n3. Juega con normalidad $Seconds segundos."
    "Para $what ${Name}:`n`n$steps$(if ($Warning) { "`n`n$Warning" })`n`n$tail"
}

# How long the measurement lasts: what is chosen above «Medir» and «Calibrar» (60, 90 or 120 s).
function Get-JuicerGuiGameSeconds {
    $item = $script:Gui.C.GameCalSeconds.SelectedItem
    $n = 0
    if ($item -and [int]::TryParse([string]$item.Tag, [ref]$n) -and $n -in 60, 90, 120) { return $n }
    60
}

# Measuring or calibrating: long, so it says what to do while it waits.
function Start-JuicerGuiGameMeasure {
    param([string]$Work)
    $g = $script:Gui.Game
    if (-not $g) { return }
    $secs = Get-JuicerGuiGameSeconds
    $page = if ($script:Gui.Page -and $script:Gui.Page.Game.Id -eq $g.Id) { $script:Gui.Page } else { $null }
    if (-not (Confirm-JuicerGui (Format-JuicerGuiMeasureQuestion $g.Name $Work $secs $page ([string]$script:Gui.GameMeasureWarn)) -YesText 'Empezar')) { return }
    # Failed or cancelled: calibrating may have put the pacer on before measuring.
    Start-JuicerGuiTask "Vuelve a $($g.Name): empieza en 10 s…" $Work @{ Game = $g.Clone(); Seconds = $secs } -Key "game|$($g.Id)|medir" -Failed { Start-JuicerGuiGameRead } -Done {
        param($r)
        Show-JuicerGuiGamePage $r.Page
        if (Test-JuicerGuiGameShown $r.Page.Game.Id) {
            $p = $script:Gui.C.GameMeasurePanel
            $i = 0
            foreach ($f in @($r.Findings)) { $p.Children.Insert($i, (New-JuicerFindingCard $f)); $i++ }
        }
        Show-JuicerGuiUndo
        Update-JuicerGuiPendingWatch $r.Pending
        Set-JuicerGuiStatus 'Terminado: el resultado está en la página del juego, en «Medir y calibrar».'
        # A calibration only proposes: it is applied here, when the person says so.
        $proposal = Get-JuicerCalibrationProposal @($r.Findings)
        if ($proposal) { Invoke-JuicerGuiCalibrationProposal $proposal $r.Page.Game }
    }
}

# What to say after applying a calibration, by what happened with it: Finding is the one that applying
# it gave back. Ok: the new rate is there, or will be when the game closes, so it can be verified.
function Format-JuicerGuiCalibrated {
    param([hashtable]$Finding, [int]$Fps)
    $did = [string]$Finding.Outcome
    if ($did -in 'Aplicado', 'YaEstaba') {
        return @{ Ok = $true; Kind = 'Information'; Status = 'Calibrado. Pulsa «Verificar (45 s)» cuando el juego esté abierto con el ritmo nuevo.'
            Text = "Ritmo aplicado: $Fps FPS.`n`nPara comprobarlo: abre el juego, ve a tu escena exigente y pulsa «Verificar (45 s)» en esta página."
        }
    }
    if ($did -eq 'Pendiente') {
        return @{ Ok = $true; Kind = 'Information'; Status = 'Calibrado: el ritmo nuevo se pone al cerrar el juego, si esta ventana sigue abierta.'
            Text = "El ritmo de $Fps FPS se pondrá al cerrar el juego.`n`nPara comprobarlo: ciérralo sin cerrar esta ventana, ábrelo otra vez, vuelve a tu escena exigente y pulsa «Verificar (45 s)» en esta página."
        }
    }
    $head = $(if ($Finding.Title) { [string]$Finding.Title } else { "No se ha podido poner el ritmo de $Fps FPS" })
    @{ Ok = $false; Kind = 'Warning'; Status = "$head."; Text = "$head.`n`n$($Finding.Detail)".Trim() }
}

# What a calibration found, to accept or drop: nothing has changed yet. Yes applies it (and offers to
# verify it); No drops it.
function Invoke-JuicerGuiCalibrationProposal {
    param([hashtable]$Proposal, [hashtable]$Game)
    $text = "Propuesta para $($Game.Name): de $($Proposal.Old) a $($Proposal.New) FPS.`n`n$($Proposal.Why)`n`nTodavía no se ha cambiado nada. ¿Aplicar $($Proposal.New) FPS?"
    if (-not (Confirm-JuicerGui $text -YesText 'Aplicar' -NoText 'Descartar')) { Set-JuicerGuiStatus 'Propuesta descartada: no se ha cambiado nada.'; return }
    Start-JuicerGuiTask "Aplicando $($Proposal.New) FPS a $($Game.Name)…" 'GameCalApply' @{ Game = $Game.Clone(); Proposal = $Proposal } -First -Failed { Start-JuicerGuiGameRead } -Done {
        param($r)
        $say = Format-JuicerGuiCalibrated (@($r.Findings)[0]) ([int]$r.Proposal.New)
        $script:Gui.Verify = $(if ($say.Ok) { @{ GameId = $r.Page.Game.Id; Proposal = $r.Proposal } } else { $null })
        Show-JuicerGuiGamePage $r.Page
        if (Test-JuicerGuiGameShown $r.Page.Game.Id) {
            $p = $script:Gui.C.GameMeasurePanel
            $i = 0
            foreach ($f in @($r.Findings)) { $p.Children.Insert($i, (New-JuicerFindingCard $f)); $i++ }
        }
        Show-JuicerGuiUndo
        Show-JuicerGuiHome
        Update-JuicerGuiPendingWatch $r.Pending
        Set-JuicerGuiStatus $say.Status
        Show-JuicerGuiMessage $say.Text $say.Kind | Out-Null
    }
}

# Verifying what was just applied: 45 s at the new rate. A step down (it still misses) comes back as a new proposal.
function Start-JuicerGuiGameVerify {
    $g = $script:Gui.Game
    $v = $script:Gui.Verify
    if (-not $g -or -not $v -or $v.GameId -ne $g.Id) { return }
    if (-not (Confirm-JuicerGui "Para verificar $($g.Name) a $($v.Proposal.New) FPS:`n`n1. El juego tiene que haber arrancado con el ritmo nuevo: si estaba abierto al aplicarlo, ciérralo y ábrelo.`n2. Ponte en la misma escena exigente de antes (no un menú), sin Alt-Tab.`n3. Pulsa «Empezar» y vuelve al juego antes de 10 segundos; juega con normalidad 45 segundos." -YesText 'Empezar')) { return }
    Start-JuicerGuiTask "Vuelve a $($g.Name): verifica en 10 s…" 'GameVerify' @{ Game = $g.Clone(); Proposal = $v.Proposal } -Failed { Start-JuicerGuiGameRead } -Done {
        param($r)
        Show-JuicerGuiGamePage $r.Page
        if (Test-JuicerGuiGameShown $r.Page.Game.Id) {
            $p = $script:Gui.C.GameMeasurePanel
            $i = 0
            foreach ($f in @($r.Findings)) { $p.Children.Insert($i, (New-JuicerFindingCard $f)); $i++ }
        }
        # Settled (kept, or put back): nothing more to verify. Still without a result: it stays to try again.
        if ($r.Decision.Action -in 'Confirmado', 'Revertir', 'Bajar') {
            $script:Gui.Verify = $null
            $script:Gui.C.BtnGameVerify.Visibility = 'Collapsed'
        }
        Show-JuicerGuiUndo
        Show-JuicerGuiHome
        Update-JuicerGuiPendingWatch $r.Pending
        Set-JuicerGuiStatus 'Verificación terminada: el resultado está en la página del juego, en «Medir y calibrar».'
        if ($r.Next) { Invoke-JuicerGuiCalibrationProposal $r.Next $r.Page.Game }
    }
}

# Showing the state is not the user changing it.
function Set-JuicerGuiUpkeep {
    param([bool]$On)
    $script:Gui.SettingUpkeep = $true
    try { $script:Gui.C.ChkUpkeep.IsChecked = $On; $script:Gui.C.ChkUpkeep.IsEnabled = $true } finally { $script:Gui.SettingUpkeep = $false }
}

# Adding a game, choosing another .exe, searching again, or optimizing them
# all; then the gallery again.
function Start-JuicerGuiGameSetup {
    param([string]$What, [hashtable]$Extra = @{})
    $args2 = @{ What = $What }
    foreach ($k in $Extra.Keys) { $args2[$k] = $Extra[$k] }
    $t = $script:Gui.Task
    if ($What -eq 'Refresh' -and $t -and $t.Work -eq 'GameSetup' -and $t.Arguments.What -eq 'Refresh') { return }
    Start-JuicerGuiTask $(if ($What -eq 'Refresh') { 'Buscando tus juegos…' } else { 'Configurando tus juegos…' }) 'GameSetup' $args2 -Key $(if ($What -ne 'Add') { "juegos|$What" } else { '' }) -Done {
        param($r)
        Show-JuicerGuiGallery $r.Games
        Show-JuicerGuiLimiter $r.Limiter
        Show-JuicerGuiSafety $r.Safety
        Update-JuicerGuiPendingWatch $r.Pending
        $res = @($r.Results)
        $bad = @($res | Where-Object { $_.Outcome -in 'Error', 'NoAplica', 'NoSeMantuvo' })
        if ($bad.Count -gt 0) {
            # The same reason for every game (no frame pacer engine) is said once.
            $why = @($bad | ForEach-Object { if ($_.Outcome -eq 'NoAplica') { [string]$_.Message } else { '{0}: {1}' -f $_.Title, $_.Message } } | Select-Object -Unique)
            Show-JuicerGuiMessage ($why -join "`n") 'Warning' | Out-Null
        }
        Show-JuicerGuiUndo
        Show-JuicerGuiHome
        Set-JuicerGuiStatus (Format-JuicerGuiGamesDone $res 'Juegos optimizados' 'Ya estaban optimizados' 'Juegos al día.')
        Start-JuicerGuiCovers
    }
}

# What the frame pacer section shows, read in the background. If its file is busy just now, that is
# what is said there: the games, or the change it was asked for with, are not lost for it.
function Get-JuicerGuiLimiter {
    try {
        Read-JuicerGuiLimiter
    } catch {
        Write-JuicerLog "No se pudo leer el frame pacer para la ventana: $_"
        @{ Unread = [string]$_.Exception.GetBaseException().Message; Limits = @() }
    }
}

function Read-JuicerGuiLimiter {
    $m = $null
    try { $m = Get-JuicerPrimaryMonitor } catch { Write-JuicerLog "Sin monitor: $_" }
    $cap = if ($m) { Get-JuicerFpsCap ([int]$m.Display.Hz) (Resolve-JuicerMonitorUse $m) $null $(if ($m.Vrr) { [int]$m.Vrr.Min } else { 0 }) @() ([double]$m.Display.ExactHz) (Get-JuicerVrrTop $m) } else { $null }
    $pacer = Read-JuicerPacer
    $limits = @(Get-JuicerFpsLimits)
    $state = $null
    try { $state = & (Get-JuicerBackend).PacerState } catch { Write-JuicerLog "Sin estado del frame pacer: $_" }
    $backend = Get-JuicerFpsBackend
    $engines = @(Get-JuicerPacerEngines)
    $allMonitors = @()
    try { $allMonitors = @(Get-JuicerMonitors) } catch { Write-JuicerLog "Sin monitores: $_" }
    @{
        Backend = $backend; Monitor = $(if ($m) { Format-JuicerMonitor $m } else { '' }); Cap = $cap
        Mode = $(if ($m) { $m.Mode } else { '' })
        # What was said by hand about it being OLED (Auto, Si, No), and what its name says.
        Oled = $(if ($m) { $said = Get-JuicerMonitorOledOverride $m; if ($null -eq $said) { 'Auto' } elseif ($said) { 'Si' } else { 'No' } } else { '' })
        OledByName = [bool]($m -and $m.Info -and (Test-JuicerOledName ([string]$m.Info.Name)))
        Limits = $limits
        Engine = $pacer.Engine; Engines = $engines; Calibrated = @($pacer.Calibrated.Keys)
        Conflicts = @(Get-JuicerPacerConflicts $state $backend $limits $m (Get-JuicerMainGpuVendor) @($allMonitors))
        # RivaTuner, when there is nothing else to pace with, or with strobing,
        # where its decimals put the pace just under the real refresh rate.
        SuggestRtss = ($engines -notcontains 'rtss') -and (-not $backend -or ($m -and (Resolve-JuicerMonitorUse $m) -eq 'Estrobo'))
    }
}

# The choices are there from the start; which one is yours arrives with the
# monitor, read in the background.
function Initialize-JuicerGuiMonitorModes {
    $c = $script:Gui.C
    if ($c.MonitorMode.Items.Count -gt 0) { return }
    $modes = Get-JuicerMonitorModes
    foreach ($k in $modes.Keys) { [void]$c.MonitorMode.Items.Add((New-JuicerUi ComboBoxItem @{ Content = $modes[$k]; Tag = $k })) }
    $c.MonitorMode.IsEnabled = $false
}

# What the panel of the screen and the frame pacer says, one short line for each thing. The long
# version of two of them (how RivaTuner is best set, the arithmetic of the rate) goes in their tooltip;
# the arithmetic is also in the page of each game. L is what Read-JuicerGuiLimiter read.
function Get-JuicerGuiPacerLines {
    param([Parameter(Mandatory)][hashtable]$L)
    $engine = switch ([string]$L.Backend) {
        'nvidia' { 'El driver de NVIDIA marca el ritmo de cada juego.' + $(if ($L.SuggestRtss) { ' Con estroboscopio, RivaTuner afina más: admite décimas.' }) }
        'rtss' { 'RivaTuner marca el ritmo de cada juego. Tiene que estar abierto: se queda en la bandeja, junto al reloj.' }
        default { 'Falta un motor: sin gráfica NVIDIA hace falta RivaTuner, que es gratis. Sin él, el frame pacer no puede actuar.' }
    }
    @{
        Note = 'Un ritmo de fotogramas para cada juego, que se aplica solo cada vez que lo abres. En la página del juego, «Calibrar» lo ajusta a lo que tu PC sostiene de verdad.'
        Engine = $engine
        EngineTip = $(if ($L.Backend) { "Marca el ritmo con: $(Format-JuicerFpsBackend $L.Backend)." } else { $null })
        Screen = $(if ($L.Monitor) { [string]$L.Monitor } else { 'No se ha podido leer, así que no hay ritmo que recomendar.' })
        Rate = $(if ($L.Cap) { "$($L.Cap.Fps) FPS$(if ($L.Cap.Exact -gt 0 -and $L.Backend -eq 'rtss') { ' ({0:N2} con RivaTuner)' -f $L.Cap.Exact })" } else { '' })
        Why = $(if ($L.Cap) { $(if ($L.Cap.Short) { [string]$L.Cap.Short } else { [string]$L.Cap.Why }) } else { '' })
        WhyTip = $(if ($L.Cap -and $L.Cap.Short) { [string]$L.Cap.Why } else { $null })
    }
}

function Show-JuicerGuiLimiter {
    param([hashtable]$L)
    if (-not $L) { return }
    $c = $script:Gui.C
    if ($L.Unread) { $c.LimitNote.Text = [string]$L.Unread; return }
    # What is in force, to tell a new choice from the one there was, and to go back to it if it fails.
    $script:Gui.Limiter = $L
    $script:Gui.Chosen = @{ MonitorMode = [string]$L.Mode; MonitorOled = [string]$L.Oled; PacerEngine = [string]$L.Engine }
    $say = Get-JuicerGuiPacerLines $L
    $c.LimitNote.Text = $say.Note
    $c.PacerScreen.Text = $say.Screen
    $c.PacerEngineNote.Text = $say.Engine
    $c.PacerEngineNote.Foreground = $(if ($L.Backend) { '#9A9AA5' } else { '#F5B400' })
    $c.PacerEngineNote.ToolTip = $say.EngineTip
    $c.PacerRate.Text = $say.Rate
    $c.PacerWhy.Text = $say.Why
    $c.PacerWhy.ToolTip = $say.WhyTip
    foreach ($name in 'PacerRate', 'PacerWhy') {
        $c[$name].Visibility = $(if ($c[$name].Text) { 'Visible' } else { 'Collapsed' })
        $c["${name}Label"].Visibility = $c[$name].Visibility
    }
    $p = $c.PacerPanel
    $p.Children.Clear()
    foreach ($f in @($L.Conflicts)) { [void]$p.Children.Add((New-JuicerFindingCard $f)) }
    # What gets in the way of every game goes above the gallery too.
    $c.PacerAlerts.Children.Clear()
    foreach ($f in @($L.Conflicts | Where-Object { $_.Severity -in 'Alto', 'Medio' })) { [void]$c.PacerAlerts.Children.Add((New-JuicerFindingCard $f)) }
    # Filling the list or choosing the saved mode is not the user changing it.
    $script:Gui.SettingMode = $true
    try {
        Initialize-JuicerGuiMonitorModes
        $c.MonitorMode.IsEnabled = [bool]$L.Mode
        foreach ($it in $c.MonitorMode.Items) { if ([string]$it.Tag -eq [string]$L.Mode) { $c.MonitorMode.SelectedItem = $it } }
        # Nothing chosen while its text changes: a list only reads the text of what it shows when it is chosen.
        $c.MonitorOled.IsEnabled = [bool]$L.Oled
        $c.MonitorOled.SelectedItem = $null
        $c.MonitorOled.Items[0].Content = 'Automático, por su nombre' + $(if (-not $L.Oled) { '' } elseif ($L.OledByName) { ': sí lo es' } else { ': no lo es' })
        foreach ($it in $c.MonitorOled.Items) { if ([string]$it.Tag -eq [string]$L.Oled) { $c.MonitorOled.SelectedItem = $it } }
        foreach ($it in $c.PacerEngine.Items) {
            $it.IsEnabled = [string]$it.Tag -eq 'Auto' -or @($L.Engines) -contains [string]$it.Tag
            if ([string]$it.Tag -eq [string]$L.Engine) { $c.PacerEngine.SelectedItem = $it }
        }
        $c.PacerEngine.IsEnabled = @($L.Engines).Count -gt 0
    } finally {
        $script:Gui.SettingMode = $false
    }
    Set-JuicerGuiButton 'BtnLimitRecalc' (@($L.Limits).Count -gt 0) 'Todavía no hay ningún juego con frame pacer que recalcular.'
    Set-JuicerGuiButton 'BtnPacerForget' (@($L.Calibrated).Count -gt 0) 'Todavía no hay ninguna calibración que olvidar.'
    $c.BtnPacerInstallRtss.Visibility = $(if ($L.SuggestRtss) { 'Visible' } else { 'Collapsed' })
}

# What is chosen in one of the lists of the panel, done when it is really chosen: the list closed,
# Enter, or going somewhere else. With the arrows, every stop on the way would be a change.
function Invoke-JuicerGuiPacerChoice {
    param([string]$Name)
    $item = $script:Gui.C[$Name].SelectedItem
    if (-not $item -or $script:Gui.SettingMode) { return }
    $tag = [string]$item.Tag
    if ($tag -eq [string]$script:Gui.Chosen[$Name]) { return }
    $script:Gui.Chosen[$Name] = $tag
    if ($Name -eq 'PacerEngine') { Start-JuicerGuiLimiter -Engine $tag; return }
    if ($Name -eq 'MonitorOled') {
        Start-JuicerGuiTask 'Guardando si tu monitor es OLED…' 'MonitorOled' @{ Oled = $tag } -Key 'oled' -Failed { Show-JuicerGuiLimiter $script:Gui.Limiter } -Done {
            param($r)
            Show-JuicerGuiLimiter $r.Limiter
            Set-JuicerGuiStatus 'Guardado: los consejos sobre tu monitor, en Equipo, lo tienen en cuenta.'
            # The ones on screen are about the other kind of panel.
            if (@($script:Gui.Findings).Count -gt 0) { Start-JuicerGuiAudit -Quiet }
        }
        return
    }
    # Failed: the list must not say what has not been saved.
    Start-JuicerGuiTask 'Guardando cómo usas el monitor…' 'MonitorMode' @{ Mode = $tag } -Key 'monitor' -Failed { Show-JuicerGuiLimiter $script:Gui.Limiter } -Done {
        param($r)
        Show-JuicerGuiLimiter $r.Limiter
        if (@($r.Limiter.Limits).Count -gt 0 -and (Confirm-JuicerGui '¿Recalcular con este modo el ritmo de los juegos que ya tienen frame pacer?' -YesText 'Recalcular' -NoText 'Ahora no')) {
            Start-JuicerGuiLimiter -Recalc
        } else {
            Set-JuicerGuiStatus 'Guardado. Los juegos a los que pongas el frame pacer usarán este modo.'
        }
    }
}

# Apart so that no test opens anything. The page of Configuración where Windows keeps the switches of
# the Store apps (ms-settings:startupapps, Windows 10 1803 and later).
function Open-JuicerStartupSettings {
    Start-Process -FilePath 'ms-settings:startupapps'
}

function Start-JuicerGuiLimiter {
    param([string[]]$Add = @(), [string[]]$Remove = @(), [switch]$Recalc, [string]$Engine = '', [switch]$Forget, [hashtable]$Priority)
    # Choosing the engine, recalculating and forgetting: the same one twice is once, with its last value.
    $key = if ($Add.Count -gt 0 -or $Remove.Count -gt 0 -or $Priority) { '' } elseif ($Engine) { 'pacer|motor' } elseif ($Forget) { 'pacer|olvidar' } else { 'pacer|recalcular' }
    Start-JuicerGuiTask 'Aplicando el frame pacer…' 'Limiter' -Key $key -Arguments @{ Add = $Add; Remove = $Remove; Fps = 0; Recalc = [bool]$Recalc; Engine = $Engine; Forget = [bool]$Forget; Priority = $Priority } -Failed { Show-JuicerGuiLimiter $script:Gui.Limiter } -Done {
        param($r)
        Show-JuicerGuiLimiter $r.Limiter
        $bad = @($r.Results | Where-Object { $_.Outcome -in 'Error', 'NoAplica', 'NoSeMantuvo' })
        if ($bad.Count -gt 0) { Show-JuicerGuiMessage (($bad | ForEach-Object { '{0}: {1}' -f $_.Title, $_.Message }) -join "`n") 'Warning' | Out-Null }
        Show-JuicerGuiUndo
        Update-JuicerGuiPendingWatch $r.Pending
        Set-JuicerGuiStatus (Format-JuicerGuiGamesDone $r.Results 'Frame pacer actualizado' 'El frame pacer ya estaba así' 'Guardado: aún no hay juegos con frame pacer.')
        if ($script:Gui.GamesLoaded) { Start-JuicerGuiGameSetup 'Refresh' }
        if ($script:Gui.Game) { Start-JuicerGuiGameRead }
    }
}

function Show-JuicerGuiGames {
    param([object[]]$Libraries)
    $c = $script:Gui.C
    $c.LibPanel.Children.Clear()
    foreach ($l in @($Libraries)) {
        $done = $l.State -eq 'Aplicado'
        $label = '{0}: {1}{2}' -f $l.Launcher, $l.Path, $(if ($done) { '  ✓ ya excluida' } else { '' })
        $cb = New-JuicerUi CheckBox @{ Content = $label; Tag = @{ Path = $l.Path; Launcher = $l.Launcher }; IsEnabled = -not $done }
        [void]$c.LibPanel.Children.Add($cb)
    }
    if (@($Libraries).Count -eq 0) {
        [void]$c.LibPanel.Children.Add((New-JuicerUi TextBlock @{ Text = 'No he encontrado bibliotecas de Steam, Epic, GOG, Xbox, EA, Ubisoft, Battle.net ni Riot. Puedes añadir otra carpeta.'; Foreground = '#9A9AA5'; TextWrapping = 'Wrap' }))
    }
}

function Start-JuicerGuiStartupList {
    $script:Gui.StartupLoaded = $true
    Start-JuicerGuiTask 'Leyendo los programas de inicio…' 'Startup' @{} { param($r) Show-JuicerGuiStartup $r.Items } -First -Quiet -Failed { $script:Gui.StartupLoaded = $false }
}

# What is ticked, on screen or hidden by a search: what is hidden is still chosen, and the question
# before doing it names it.
function Get-JuicerCheckedTags {
    param([hashtable]$Checks)
    @(foreach ($k in $Checks.Keys) {
            $e = $Checks[$k]
            $cb = if ($e -is [hashtable]) { $e.Check } else { $e }
            if ($cb.IsChecked -and $cb.IsEnabled) { $k }
        })
}

# Undoing those entries. The same ones asked for twice while something else runs are once.
function Start-JuicerGuiUndo {
    param([string[]]$Ids, [string]$Status = 'Deshaciendo…', [string]$Key)
    if (-not $Key) { $Key = 'deshacer|' + ((@($Ids) | Sort-Object) -join ',') }
    Start-JuicerGuiTask $Status 'Run' @{ Undo = @($Ids) } { param($r) Complete-JuicerGuiRun $r } -Key $Key
}

# «Deshacer todo», with what it says it leaves on already read. After it, the scheduled tasks that are
# still there: they are not changes in the journal, and Win Juicer would go on working at sign-in.
function Invoke-JuicerGuiUndoAll {
    param([object[]]$Tasks)
    $journal = Read-JuicerJournalSafe
    if ($journal.Count -eq 0) { return }
    if (-not (Confirm-JuicerGui (Format-JuicerUndoAllConfirm $journal -ActiveTasks @($Tasks | Where-Object { $_ })) -YesText 'Deshacer todo')) { return }
    $ids = @($journal | ForEach-Object { $_.Id })
    [array]::Reverse($ids)
    Start-JuicerGuiTask 'Deshaciendo todo…' 'Run' @{ Undo = $ids } {
        param($r)
        Complete-JuicerGuiRun $r
        Start-JuicerGuiTask 'Mirando qué tareas siguen activas…' 'ActiveTasks' @{} { param($t) Invoke-JuicerGuiTasksOff @($t.Tasks) } -First -Quiet -Key 'deshacer todo|después'
    } -Key 'deshacer todo'
}

function Invoke-JuicerGuiTasksOff {
    param([object[]]$Tasks)
    $on = @($Tasks | Where-Object { $_ })
    $ask = Format-JuicerTasksOffConfirm $on
    if (-not $ask -or -not (Confirm-JuicerGui $ask -YesText 'Quitar' -NoText 'Dejar como está')) { return }
    Start-JuicerGuiTask 'Quitando las tareas…' 'TasksOff' @{ Tasks = $on } {
        param($r)
        Set-JuicerGuiUpkeep ([bool]$r.Upkeep)
        # Ajuste fino shows whether it is watched: read again the next time it is opened.
        $script:Gui.FineLoaded = $false
        $stuck = @($r.Stuck | Where-Object { $_ })
        if ($stuck.Count -gt 0) {
            Show-JuicerGuiMessage ("No se ha podido quitar:`n`n" + (@($stuck | ForEach-Object { "· $($_.What): $($_.Error)" }) -join "`n")) 'Warning' | Out-Null
        } else {
            Set-JuicerGuiStatus 'Hecho: tareas quitadas.'
        }
    }
}

# Of the preferences and components an imported file asks for, the ones that would change something
# here, as Get-JuicerConfigToggles does for the console but from what the window has already read:
# asking Windows for the state of its components takes seconds. What is not known stays.
function Select-JuicerGuiImportToggles {
    param([hashtable]$Toggles, [hashtable]$States)
    $out = @{}
    foreach ($id in $Toggles.Keys) {
        $s = $States[$id]
        $state = if (-not $s) { '' } elseif ($Toggles[$id]) { [string]$s.State } else { [string]$s.Inverse }
        if (-not $state -or $state -in 'Pendiente', 'Parcial') { $out[$id] = $Toggles[$id] }
    }
    $out
}

# The ones left out of that for another reason than being already as asked: they do not apply here, or
# could not be read. From what the window has already read too; in the shape Format-JuicerLeftOut words.
function Get-JuicerGuiImportLeftOut {
    param([hashtable]$Toggles, [hashtable]$States)
    foreach ($id in @($Toggles.Keys | Sort-Object)) {
        $s = $States[$id]
        if (-not $s) { continue }
        $on = [bool]$Toggles[$id]
        $state = $(if ($on) { [string]$s.State } else { [string]$s.Inverse })
        if (-not $state -or $state -in 'Aplicado', 'Pendiente', 'Parcial') { continue }
        $t = Find-JuicerTweak $id
        @{ Id = $id; Title = $(if ($t) { [string]$t.Title } else { $id }); State = $state; Reason = $(if ($on) { [string]$s.Reason } else { [string]$s.InverseReason }) }
    }
}

# The question before taking away what is ticked in Debloat: @{ Text; Kind }. Apps: as
# Get-JuicerDebloatState gives them; Titles: the rest of what is ticked. What goes for good with an app
# is said, and then Enter alone does not do it.
function Format-JuicerGuiRemoveConfirm {
    param([object[]]$Apps = @(), [string[]]$Titles = @())
    $list = @($Apps | Where-Object { $_ })
    $needed = @($list | Where-Object { $_.Need } | ForEach-Object { "· $($_.Title): $($_.Need)" })
    $gone = @($list | Where-Object { $_.Retired } | ForEach-Object { "· $($_.Title): $($_.Retired)" })
    $names = @($list | ForEach-Object { [string]$_.Name })
    $lost = Get-JuicerAppRemovalWarning $names
    $notes = @($names | Where-Object { (Find-JuicerDebloatApp $_).Data })
    $text = "Se quitará:`n`n" + ((@($list | ForEach-Object { [string]$_.Title }) + @($Titles | Where-Object { $_ }) | ForEach-Object { "· $_" }) -join "`n")
    if ($needed.Count -gt 0) { $text += "`n`nTu equipo las usa:`n" + ($needed -join "`n") }
    if ($gone.Count -gt 0) { $text += "`n`nPuede que no se puedan volver a instalar:`n" + ($gone -join "`n") }
    if ($lost) { $text += "`n`n$lost" }
    @{ Text = "$text`n`n¿Seguir?"; Kind = $(if ($needed.Count -or $gone.Count -or $notes.Count) { 'Warning' } else { 'Question' }) }
}

# The question before optimizing every game. Engine is what sets the pace here: only the NVIDIA driver
# does it without getting into the game. Not known yet, nothing is said about it.
function Format-JuicerGuiOptimizeAllConfirm {
    param([int]$Count, [string]$Engine = '')
    $how = switch ($Engine) {
        'nvidia' { ', sin inyectar nada en él, y se puede deshacer.' }
        'rtss' { ', con el enganche de RivaTuner, que tiene que estar abierto. Los juegos con antitrampas se dejan como están. Se puede deshacer.' }
        default { ', y se puede deshacer.' }
    }
    "$(if ($Count -eq 1) { 'A tu juego' } else { "A tus $Count juegos" }): el frame pacer a la medida de tu monitor y, si tienes dos gráficas, la potente.`n`nSe aplica solo cada vez que abras cada juego$how ¿Seguir?"
}

# The question before applying an imported configuration: @{ Text; Kind }. The components that cost
# something say it here, as when they are turned on one by one; LeftOut, what the file asks for and is
# not going to be done.
function Format-JuicerGuiImportConfirm {
    param([hashtable]$Config, [object[]]$LeftOut = @())
    $text = "Se aplicará:`n`n$(Format-JuicerConfigSummary $Config)"
    $costs = @(foreach ($id in @($Config.Toggles.Keys | Sort-Object)) {
            $t = Find-JuicerTweak $id
            if ($Config.Toggles[$id] -and $t -and $t.Ask) { "· $($t.Title): $($t.Cost)" }
        })
    if ($costs.Count -gt 0) { $text += "`n`nOjo con lo que cuesta:`n$($costs -join "`n")" }
    $lost = Get-JuicerAppRemovalWarning @($Config.Apps)
    if ($lost) { $text += "`n`n$lost" }
    $out = @(Format-JuicerLeftOut $LeftOut)
    if ($out.Count -gt 0) { $text += "`n`nSe queda fuera:`n$($out -join "`n")" }
    $gone = @($Config.Apps | Where-Object { (Test-JuicerAppGone "app:$_") -or (Find-JuicerDebloatApp $_).Data })
    @{ Text = "$text`n`nLo que no aplique en este equipo se saltará solo. ¿Seguir?"; Kind = $(if ($costs.Count -or $gone.Count) { 'Warning' } else { 'Question' }) }
}

function Register-JuicerGuiHandlers {
    $c = $script:Gui.C
    $h = @{
        BtnAudit              = { Start-JuicerGuiAudit }
        BtnMeasure            = { Start-JuicerGuiMeasure $false }
        BtnConnection         = { Invoke-JuicerGuiConnection }
        BtnNewsAll            = { if ($script:Gui.News) { Show-JuicerGuiMessage $script:Gui.News.All | Out-Null } }
        BtnNewsClose          = {
            $script:Gui.News = $null
            Show-JuicerGuiNews
        }
        BtnFineSave           = {
            $c = $script:Gui.C
            $cpu = ([string]$c.FineCpu.Text).Trim(); $gpu = ([string]$c.FineGpu.Text).Trim()
            if (-not $cpu -and -not $gpu) { Show-JuicerGuiMessage 'Escribe qué has aplicado al procesador, a la gráfica o a los dos.' | Out-Null; return }
            $tool = if ($c.FineGpuTool.SelectedItem) { [string]$c.FineGpuTool.SelectedItem.Tag } else { '' }
            Start-JuicerGuiFineTune @{ Save = $true; Cpu = $cpu; Gpu = $gpu; Tool = $tool; Watch = [bool]$c.FineWatch.IsChecked }
        }
        BtnFineForget         = {
            if (-not (Confirm-JuicerGui '¿Olvidar tu ajuste apuntado y dejar de comprobarlo al iniciar sesión? No cambia nada en la BIOS ni en la gráfica.' 'Warning' -YesText 'Olvidar')) { return }
            Start-JuicerGuiFineTune @{ Forget = $true }
        }
        BtnFrameMeasure       = {
            $item = $script:Gui.C.FrameSeconds.SelectedItem
            $secs = if ($item) { [int]$item.Tag } else { 60 }
            Start-JuicerGuiTask 'Preparando la medida…' 'Frames' @{ Seconds = $secs } {
                param($r)
                $p = $script:Gui.C.FramePanel
                $p.Children.Clear()
                foreach ($f in @($r.Findings)) { [void]$p.Children.Add((New-JuicerFindingCard $f)) }
                Set-JuicerGuiStatus 'Medida terminada: el resultado está en la pestaña Juegos.'
            }
        }
        BtnMeasureReset       = {
            if (-not (Confirm-JuicerGui '¿Empezar la comparación desde ahora? La medida inicial anterior se descarta.' 'Warning' -YesText 'Empezar de nuevo')) { return }
            Start-JuicerGuiMeasure $true
        }
        BtnUpdateNow          = {
            $u = $script:Gui.Update
            if (-not $u) { return }
            # The window does not close while something is being changed: said before asking.
            if ((Get-JuicerGuiCloseState).Action -eq 'Refuse') { Show-JuicerGuiMessage 'Win Juicer está trabajando. Espera a que termine y vuelve a pulsar «Actualizar ahora».' 'Warning' | Out-Null; return }
            if (-not (Confirm-JuicerGui "$($u.Text)`n`n$($u.Detail)`n`nSe abrirá una ventana de PowerShell con la orden publicada:`n`n$($u.Command)`n`nDescarga la versión nueva, comprueba que es exactamente la publicada (SHA256) y la abre; antes te pide permisos de administrador. Win Juicer se cerrará ahora. Lo que has cambiado se queda como está, y sigue en Deshacer. Si lo abres desde la carpeta de un zip, esa carpeta no cambia: usa la orden o descarga el zip nuevo.`n`n¿Actualizar ahora?" -YesText 'Actualizar')) { return }
            # It starts once the window has closed (Complete-JuicerGuiClose) and not before: if in the end
            # it does not close, there is no update looking for a Win Juicer that is still open.
            $script:Gui.UpdateOnClose = $u
            $script:Gui.Window.Close()
        }
        BtnDriftReapply       = {
            $drift = @(@($script:Gui.Snapshot.Drift) | Where-Object { $_ })
            $ids = @($drift | Where-Object { $_.Kind -ne 'Fps' } | ForEach-Object { [string]$_.Id })
            # The caps the driver wiped go back through the limiter, not the catalog.
            $fps = @($drift | Where-Object { $_.Kind -eq 'Fps' } | ForEach-Object { [string]$_.Exe })
            if ($ids.Count -eq 0 -and $fps.Count -eq 0) { return }
            # The normal way: Extremo ones are confirmed one by one, then a question for the rest.
            Invoke-JuicerGuiApply $ids -FpsExes $fps
        }
        BtnReboot             = { Invoke-JuicerGuiRestart }
        BtnExplorer           = { Invoke-JuicerGuiExplorer }
        BtnHomeReboot         = { Invoke-JuicerGuiRestart }
        BtnHomeResultAll      = { if ($script:Gui.LastRun) { Show-JuicerGuiMessage $script:Gui.LastRun.All | Out-Null } }
        BtnHomeResultClose    = {
            $script:Gui.LastRun = $null
            Show-JuicerGuiHomeResult
        }
        BtnUpdateCopy         = {
            ('System.Windows.Clipboard' -as [type])::SetText($script:OneLineCommand)
            Set-JuicerGuiStatus 'Orden copiada. Cierra Win Juicer, abre PowerShell y pégala.'
        }
        BtnAuditSave          = {
            if (@($script:Gui.Findings).Count -eq 0) { Show-JuicerGuiMessage 'El diagnóstico todavía no ha terminado.' | Out-Null; return }
            $p = Save-JuicerAuditReport '' (Format-JuicerHardwareSummary $script:Gui.Hw) $script:Gui.Findings
            Show-JuicerGuiMessage "Informe guardado en el escritorio`n`n$p`n`n$(Get-JuicerReportNotice)" | Out-Null
        }
        BtnLibRefresh         = { Start-JuicerGuiGames }
        BtnLimitRecalc        = { Start-JuicerGuiLimiter -Recalc }
        BtnPacerForget        = {
            if (-not (Confirm-JuicerGui '¿Olvidar lo que encontró la calibración y volver al ritmo recomendado para tu monitor?' 'Warning' -YesText 'Olvidar')) { return }
            Start-JuicerGuiLimiter -Forget
        }
        BtnGamesOptimize      = {
            $games = @($script:Gui.Games | Where-Object { -not $_.Hidden })
            if ($games.Count -eq 0) { Show-JuicerGuiMessage 'Todavía no hay juegos en la galería.' | Out-Null; return }
            $engine = $(if ($script:Gui.Limiter) { [string]$script:Gui.Limiter.Backend } else { '' })
            if (-not (Confirm-JuicerGui (Format-JuicerGuiOptimizeAllConfirm $games.Count $engine) -YesText 'Optimizar')) { return }
            Start-JuicerGuiGameSetup 'Recomendado' @{ Games = @($games | ForEach-Object { $_.Clone() }); Fps = 0 }
        }
        BtnGamesRefresh       = { Start-JuicerGuiGameSetup 'Refresh' }
        BtnOpenLog            = {
            $p = Get-JuicerLogPath
            if (-not (Test-Path -LiteralPath $p)) { Show-JuicerGuiMessage 'Todavía no hay nada en el registro de Win Juicer.' | Out-Null; return }
            # The Notepad and not the folder: it is for administrators only, and the Explorer would ask for permission.
            Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\notepad.exe') -ArgumentList "`"$p`""
        }
        BtnGamesShowHidden    = {
            # Only redraws what is already in memory: nothing to wait for.
            $script:Gui.ShowHidden = -not $script:Gui.ShowHidden
            Show-JuicerGuiGallery $script:Gui.Games
        }
        BtnGameHide           = {
            $g = $script:Gui.Game
            if (-not $g) { return }
            Start-JuicerGuiGameAction $(if ($g.Hidden) { 'Mostrar' } else { 'Ocultar' })
        }
        BtnPacerOptions       = {
            $o = $script:Gui.C.PacerOptions
            $o.Visibility = $(if ($o.Visibility -eq 'Visible') { 'Collapsed' } else { 'Visible' })
            # It opens under the button, which can be at the bottom of what is in sight.
            if ($o.Visibility -eq 'Visible') { $o.UpdateLayout(); $o.BringIntoView() }
        }
        BtnGameBack           = { Close-JuicerGuiGame }
        BtnGameWhy            = {
            # Open and close the explanation of the automatic rate.
            $t = $script:Gui.C.GameWhyText
            $t.Visibility = $(if ($t.Visibility -eq 'Visible') { 'Collapsed' } else { 'Visible' })
        }
        BtnGameIntroClose     = {
            $script:Gui.C.GameIntro.Visibility = 'Collapsed'
            try { Save-JuicerUiPrefs @{ GameIntroSeen = $true } } catch { Write-JuicerLog "No se pudo guardar la preferencia de la ventana: $_" }
            if ($script:Gui.Page) { $script:Gui.Page.IntroSeen = $true }
        }
        BtnNvRestore          = {
            $backups = @(Get-JuicerNvBackups)
            if ($backups.Count -eq 0) { Show-JuicerGuiMessage 'No hay ninguna copia de los perfiles de NVIDIA: Win Juicer la hace sola antes de su primer cambio en ellos, y todavía no ha hecho ninguno.' | Out-Null; return }
            if (-not (Confirm-JuicerGui ("Copia de $($backups[0].Date).`n`n" + (Get-JuicerNvRestoreWarning) + "`n`n¿Restaurar?") 'Warning' -YesText 'Restaurar')) { return }
            Start-JuicerGuiTask 'Restaurando los perfiles de NVIDIA…' 'NvRestore' @{} {
                param($r)
                Show-JuicerGuiMessage $r.Restore.Message $(if ($r.Restore.Ok) { 'Information' } else { 'Warning' }) | Out-Null
                Set-JuicerGuiStatus 'Listo.'
            }
        }
        BtnGameOptimize       = { Start-JuicerGuiGameAction 'Optimizar' }
        BtnGameClear          = {
            $g = $script:Gui.Game
            if (-not $g -or -not (Confirm-JuicerGui "¿Quitar a $($g.Name) todo lo que le puso Win Juicer (frame pacer, gráfica, prioridad)?" -YesText 'Quitar')) { return }
            Start-JuicerGuiGameAction 'Quitar'
        }
        BtnGameExe            = {
            $g = $script:Gui.Game
            if (-not $g -or -not $g.Dir) { Show-JuicerGuiMessage 'De este juego sólo se conoce el nombre de su .exe: añádelo con «Añadir un juego…».' | Out-Null; return }
            $d = New-Object Microsoft.Win32.OpenFileDialog
            $d.Filter = 'Juegos (*.exe)|*.exe'
            $d.Title = 'El .exe que se ejecuta de verdad (no el lanzador)'
            $d.InitialDirectory = $g.Dir
            if ($d.ShowDialog()) { Start-JuicerGuiGameAction 'Exe' $d.FileName }
        }
        BtnGameFpsSet         = {
            $t = ([string]$script:Gui.C.GameFps.Text).Trim()
            if ($t -notmatch '^\d{1,4}$' -or [int]$t -lt 20 -or [int]$t -gt 1000) { Show-JuicerGuiMessage 'Escribe un número de 20 a 1000.' | Out-Null; return }
            Start-JuicerGuiGameAction 'Fps' ([int]$t)
        }
        BtnGameCalibrate      = { Start-JuicerGuiGameMeasure 'GameCalibrate' }
        BtnGameVerify         = { Start-JuicerGuiGameVerify }
        BtnGameMeasure        = { Start-JuicerGuiGameMeasure 'GameMeasure' }
        BtnGameInstallRtss    = {
            if (-not (Test-JuicerWinget)) { Show-JuicerGuiMessage 'Para instalarlo desde aquí hace falta winget: instala o actualiza «Instalador de aplicación» desde Microsoft Store. También puedes descargarlo de guru3d.com.' 'Warning' | Out-Null; return }
            Start-JuicerWinget 'install' @('Guru3D.RTSS')
            Show-JuicerGuiMessage 'RivaTuner se está instalando en su propia ventana. Cuando acabe, ábrelo y deja activado «Start with Windows»: RivaTuner sólo marca el ritmo mientras está abierto (se queda en la bandeja, junto al reloj). Después, pulsa «Volver a buscar» en Juegos.' | Out-Null
        }
        BtnPacerInstallRtss   = { & $script:Gui.Handlers['BtnGameInstallRtss'] }
        BtnHomeOptimize       = { Invoke-JuicerGuiHomeOptimize }
        BtnShieldOn           = { Invoke-JuicerGuiShieldOn 2 }
        BtnShieldOnSoft       = { Invoke-JuicerGuiShieldOn 1 }
        BtnShieldUp           = { Invoke-JuicerGuiShieldUp }
        BtnShieldX            = { Invoke-JuicerGuiShieldBlock 'X' }
        BtnShieldReddit       = { Invoke-JuicerGuiShieldBlock 'Reddit' }
        BtnShieldTumblr       = { Invoke-JuicerGuiShieldBlock 'Tumblr' }
        BtnShieldBlock        = { Invoke-JuicerGuiShieldBlock $script:Gui.C.ShieldWeb.Text }
        BtnShieldCheck        = { Invoke-JuicerGuiShieldCheck }
        BtnHomeGames          = { Close-JuicerGuiGame; $script:Gui.C.Tabs.SelectedItem = $script:Gui.C.TabJuegos }
        BtnHomeAudit          = { $script:Gui.C.Tabs.SelectedItem = $script:Gui.C.TabEquipo }
        BtnHomeUndo           = { & $script:Gui.Handlers['BtnUndoAll'] }
        BtnGamesAdd           = {
            $d = New-Object Microsoft.Win32.OpenFileDialog
            $d.Filter = 'Juegos (*.exe)|*.exe'
            if ($d.ShowDialog()) { Start-JuicerGuiGameSetup 'Add' @{ Exe = $d.FileName } }
        }
        BtnLibFolder          = {
            Add-Type -AssemblyName System.Windows.Forms
            $d = ('System.Windows.Forms.FolderBrowserDialog' -as [type])::new()
            $d.Description = 'Carpeta de juegos que Defender no debe analizar al abrir'
            if ($d.ShowDialog() -eq 'OK') {
                $cb = New-JuicerUi CheckBox @{ Content = $d.SelectedPath; Tag = @{ Path = $d.SelectedPath; Launcher = '' }; IsChecked = $true }
                [void]$script:Gui.C.LibPanel.Children.Add($cb)
            }
        }
        BtnLibAdd             = {
            $sel = @($script:Gui.C.LibPanel.Children | Where-Object { $_.IsChecked -and $_.IsEnabled -and $_.Tag -is [hashtable] } | ForEach-Object { $_.Tag })
            if ($sel.Count -eq 0) { Show-JuicerGuiMessage 'No hay ninguna carpeta seleccionada.' | Out-Null; return }
            $list = ($sel | ForEach-Object { '· ' + $_.Path }) -join "`n"
            if (-not (Confirm-JuicerGui "EXTREMO: Defender dejará de analizar al abrirse los archivos de:`n`n$list`n`nUn archivo malicioso ahí dentro no se detectaría al abrirse. ¿Seguir?" 'Warning' -YesText 'Excluir')) { return }
            $games = @($sel | ForEach-Object { @{ Kind = 'defender'; Path = $_.Path; Launcher = $_.Launcher } })
            Start-JuicerGuiTask 'Añadiendo exclusiones…' 'Run' @{ Games = $games } { param($r) Complete-JuicerGuiRun $r; Start-JuicerGuiGames }
        }
        BtnAuditRecommended   = {
            $ids = Get-JuicerSelection 'Recomendado' @(Get-JuicerCatalog) $script:Gui.Snapshot.States $script:Gui.Advice
            if ($ids.Count -eq 0) { Show-JuicerGuiMessage (Get-JuicerGuiNothingLeft @(Get-JuicerCatalog) $script:Gui.Snapshot.States $script:Gui.Advice).Text | Out-Null; return }
            Invoke-JuicerGuiApply $ids
        }
        BtnSelRecomendado     = { Select-JuicerGuiTweaks 'Recomendado' }
        BtnSelSeguro          = { Select-JuicerGuiTweaks 'Seguro' }
        BtnSelRendimiento     = { Select-JuicerGuiTweaks 'Rendimiento' }
        BtnSelExtremo         = { Select-JuicerGuiTweaks 'Extremo' }
        BtnSelNinguno         = { Select-JuicerGuiTweaks 'Ninguno' }
        BtnApply              = { Invoke-JuicerGuiApply (Get-JuicerGuiCheckedTweaks) }
        BtnSimulate           = { Invoke-JuicerGuiApply (Get-JuicerGuiCheckedTweaks) -Simulate }
        BtnSelSave            = {
            $ids = @(Get-JuicerGuiCheckedTweaks)
            if ($ids.Count -eq 0) { Show-JuicerGuiMessage 'Marca primero los ajustes que quieres guardar en tu perfil.' | Out-Null; return }
            $d = New-Object Microsoft.Win32.SaveFileDialog
            $d.Filter = 'Selección de Win Juicer (*.json)|*.json'
            $d.FileName = 'mi-seleccion-winjuicer.json'
            if (-not $d.ShowDialog($script:Gui.Window)) { return }
            [IO.File]::WriteAllText($d.FileName, (ConvertTo-JuicerJson (New-JuicerSelectionConfig $ids)), (New-Object Text.UTF8Encoding $false))
            Set-JuicerGuiStatus "Selección de $(Format-JuicerCount $ids.Count 'ajuste') guardada en $($d.FileName)."
        }
        BtnSelLoad            = {
            $d = New-Object Microsoft.Win32.OpenFileDialog
            $d.Filter = 'Selección o configuración de Win Juicer (*.json)|*.json'
            if (-not $d.ShowDialog($script:Gui.Window)) { return }
            $cfg = Read-JuicerConfig $d.FileName
            $n = 0
            foreach ($k in $script:Gui.Checks.Keys) {
                $cb = $script:Gui.Checks[$k]
                if (-not $cb.IsEnabled) { continue }
                $cb.IsChecked = @($cfg.Tweaks) -contains $k
                if ($cb.IsChecked) { $n++ }
            }
            Set-JuicerGuiTweakFilter
            $skip = @($cfg.Unknown).Count
            Set-JuicerGuiStatus ("$(if ($n -eq 1) { 'Marcado 1 ajuste' } else { "Marcados $n ajustes" }) de $(Split-Path -Leaf $d.FileName)." + $(if ($skip) { " $skip no los conoce esta versión." } else { '' }) + ' Revísalos y pulsa «Aplicar seleccionados».')
        }
        BtnUndoSelected       = {
            $ids = @(Get-JuicerGuiCheckedTweaks | Where-Object { $script:Gui.Snapshot.States[$_].Undoable })
            if ($ids.Count -eq 0) { Show-JuicerGuiMessage 'Ninguno de los seleccionados lo cambió Win Juicer: no hay nada que deshacer.' | Out-Null; return }
            Invoke-JuicerGuiUndoSome $ids
        }
        BtnExport             = {
            $d = New-Object Microsoft.Win32.SaveFileDialog
            $d.Filter = 'Configuración de Win Juicer (*.json)|*.json'
            $d.FileName = 'winjuicer-config.json'
            if (-not $d.ShowDialog($script:Gui.Window)) { return }
            $cfg = Export-JuicerConfig $d.FileName
            $n = @($cfg.Tweaks).Count + $cfg.Toggles.Count + @($cfg.Apps).Count + $(if ($cfg.Dns) { 1 } else { 0 })
            if ($n -eq 0) { Show-JuicerGuiMessage 'Guardado, pero vacío: Win Juicer todavía no ha cambiado nada en este equipo.' | Out-Null; return }
            Show-JuicerGuiMessage "Guardado en $($d.FileName):`n`n$(Format-JuicerConfigSummary (Read-JuicerConfig $d.FileName))`n`nEn el otro equipo, Importar lo aplica. Programas de inicio y ajustes de juegos no se exportan: son de este PC." | Out-Null
        }
        BtnImport             = {
            $d = New-Object Microsoft.Win32.OpenFileDialog
            $d.Filter = 'Configuración de Win Juicer (*.json)|*.json'
            if (-not $d.ShowDialog($script:Gui.Window)) { return }
            $cfg = Read-JuicerConfig $d.FileName
            $n = @($cfg.Tweaks).Count + $cfg.Toggles.Count + @($cfg.Apps).Count + $(if ($cfg.Dns) { 1 } else { 0 })
            if ($n -eq 0) { Show-JuicerGuiMessage "No hay nada que aplicar en $($d.FileName)." | Out-Null; return }
            # The same per-item questions as applying from Ajustes or removing from Debloat: a file
            # from another PC must not slip in what would be asked one by one here.
            $split = Split-JuicerImportApps $cfg.Apps $script:Gui.Hw
            if ($split.Needed.Count -gt 0) {
                Show-JuicerGuiMessage ("No se quitarán estas apps: tu equipo las usa.`n`n" + ($split.Needed -join "`n")) 'Warning' | Out-Null
            }
            $cfg.Apps = @(Select-JuicerGuiCarefulApps $split.Keep)
            $keepTweaks = @(Select-JuicerGuiExtreme @($cfg.Tweaks | ForEach-Object { Find-JuicerTweak $_ } | Where-Object { $_ }))
            $cfg.Tweaks = @($keepTweaks | ForEach-Object { $_.Id })
            # A preference that is already as the file asks is neither promised nor clicked; one that
            # cannot be put here is named.
            $left = @(Get-JuicerGuiImportLeftOut $cfg.Toggles $script:Gui.Snapshot.States)
            $cfg.Toggles = Select-JuicerGuiImportToggles $cfg.Toggles $script:Gui.Snapshot.States
            $n = @($cfg.Tweaks).Count + $cfg.Toggles.Count + @($cfg.Apps).Count + $(if ($cfg.Dns) { 1 } else { 0 })
            if ($n -eq 0) { Show-JuicerGuiMessage ('No queda nada que aplicar de esa configuración.' + $(if ($left.Count -gt 0) { "`n`nSe queda fuera:`n$(@(Format-JuicerLeftOut $left) -join "`n")" } else { '' })) | Out-Null; return }
            $ask = Format-JuicerGuiImportConfirm $cfg $left
            if (-not (Confirm-JuicerGui $ask.Text $ask.Kind -YesText 'Aplicar')) { return }
            $toggles = @($cfg.Toggles.Keys | ForEach-Object { @{ Id = $_; On = [bool]$cfg.Toggles[$_] } })
            Start-JuicerGuiTask 'Aplicando la configuración importada…' 'Run' @{
                Ids = $cfg.Tweaks; Apps = $cfg.Apps; Dns = $cfg.Dns; Toggles = $toggles; RestorePoint = [bool]$script:Gui.C.ChkRestorePoint.IsChecked
            } { param($r) Complete-JuicerGuiRun $r }
        }
        BtnPlanAdd            = { if ($script:Gui.PlanId) { Invoke-JuicerGuiApply @($script:Gui.PlanId) } }
        BtnPlanRemove         = {
            $id = $script:Gui.PlanId
            if (-not $id -or -not (Get-JuicerJournalEntry (Read-JuicerJournalSafe) $id)) { Show-JuicerGuiMessage 'Win Juicer no ha cambiado el plan de energía: no hay nada que quitar.' | Out-Null; return }
            Start-JuicerGuiUndo @($id) 'Quitando el plan…'
        }
        BtnDns                = {
            $item = $script:Gui.C.DnsCombo.SelectedItem
            if (-not $item) { return }
            Start-JuicerGuiTask 'Cambiando el DNS…' 'Run' @{ Dns = [string]$item.Tag } { param($r) Complete-JuicerGuiRun $r } -Key 'dns'
        }
        BtnDnsUndo            = { Start-JuicerGuiUndo @('red.dns') 'Devolviendo el DNS…' 'dns' }
        BtnDebloatRecommended = { foreach ($e in $script:Gui.AppChecks.Values) { if ($e.App) { $e.Check.IsChecked = [bool]$e.App.Recommended } } }
        BtnDebloatNone        = { foreach ($e in $script:Gui.AppChecks.Values) { $e.Check.IsChecked = $false } }
        BtnDebloatRefresh     = { Start-JuicerGuiDebloat }
        BtnDebloatReinstall   = { Show-JuicerGuiUndo; $script:Gui.C.Tabs.SelectedItem = $script:Gui.C.TabDeshacer }
        BtnDebloatRemove      = {
            $tags = Get-JuicerCheckedTags $script:Gui.AppChecks
            if ($tags.Count -eq 0) { Show-JuicerGuiMessage 'No hay ninguna app seleccionada.' | Out-Null; return }
            $apps = @($tags | Where-Object { $script:Gui.AppChecks[$_].App })
            $ids = @($tags | Where-Object { $script:Gui.AppChecks[$_].Tweak })
            # The «con cuidado» ones on their own first, as when importing and in the console.
            $apps = @(Select-JuicerGuiCarefulApps $apps)
            if ($apps.Count + $ids.Count -eq 0) { return }
            $ask = Format-JuicerGuiRemoveConfirm @($apps | ForEach-Object { $script:Gui.AppChecks[$_].App }) @($ids | ForEach-Object { [string]$script:Gui.AppChecks[$_].Tweak.Title })
            if (-not (Confirm-JuicerGui $ask.Text $ask.Kind -YesText 'Quitar')) { return }
            Start-JuicerGuiTask 'Quitando apps…' 'Run' @{ Apps = $apps; Ids = $ids; RestorePoint = [bool]$script:Gui.C.ChkRestorePoint.IsChecked } { param($r) Complete-JuicerGuiRun $r } -Key ('quitar|' + ((@($apps) + @($ids) | Sort-Object) -join ','))
        }
        BtnInstallSuggested   = { foreach ($e in $script:Gui.InstallChecks.Values) { $e.Check.IsChecked = ($e.Suggested -and -not $e.Installed) }; Update-JuicerGuiInstallCount }
        BtnInstallNone        = { foreach ($e in $script:Gui.InstallChecks.Values) { $e.Check.IsChecked = $false }; Update-JuicerGuiInstallCount }
        BtnInstall            = { Invoke-JuicerGuiWinget 'install' }
        BtnUninstall          = { Invoke-JuicerGuiWinget 'uninstall' }
        BtnUpgradeAll         = { Invoke-JuicerGuiWinget 'upgrade' }
        BtnInstalledRefresh   = { Start-JuicerGuiInstalled }
        BtnStartupRefresh     = { Start-JuicerGuiStartupList }
        BtnStartupStore       = { Open-JuicerStartupSettings }
        BtnStartupJunk        = {
            # Not the ones only Windows can change: they would be promised and stay as they are.
            $junk = @($script:Gui.Startup | Where-Object { $_.Enabled -and $_.Verdict -eq 'Prescindible' -and -not $_.ReadOnly })
            if ($junk.Count -eq 0) { Show-JuicerGuiMessage 'No hay nada prescindible arrancando con Windows.' | Out-Null; return }
            $list = ($junk | ForEach-Object { "· $($_.Name): $($_.Why)" }) -join "`n"
            if (-not (Confirm-JuicerGui "Dejarán de arrancar con Windows (no se desinstala nada):`n`n$list`n`n¿Seguir?" -YesText 'Desactivar')) { return }
            Start-JuicerGuiTask 'Desactivando programas de inicio…' 'Startup' @{ Disable = $junk } {
                param($r)
                Show-JuicerGuiStartup $r.Items
                Show-JuicerGuiResults $r.Results
                Show-JuicerGuiUndo
            }
        }
        BtnCleanup            = {
            Start-JuicerGuiTask 'Calculando cuánto se liberaría…' 'CleanupPreview' @{} {
                param($r)
                if (Confirm-JuicerGui ("Esto se limpiaría ahora:`n`n" + (@($r.Lines) -join "`n") + "`n`n$(Get-JuicerCleanupWarning)`n`n¿Seguir?") 'Warning' -YesText 'Limpiar') {
                    Start-JuicerModuleWindow 'Invoke-JuicerCleanup' 'Win Juicer: limpieza'
                }
            } -First -Quiet
        }
        BtnOptimize           = {
            Start-JuicerGuiTask 'Mirando qué discos tienes…' 'OptimizeWarning' @{} {
                param($r)
                if (-not $r.Warn -or (Confirm-JuicerGui "$($r.Warn) ¿Seguir?" -YesText 'Optimizar')) { Start-JuicerModuleWindow 'Invoke-JuicerDriveOptimize' 'Win Juicer: optimizar unidades' }
            } -First -Quiet
        }
        BtnComponents         = { Start-JuicerModuleWindow 'Invoke-JuicerComponentCleanup' 'Win Juicer: limpiar componentes' }
        BtnRepair             = { Start-JuicerModuleWindow 'Invoke-JuicerSystemRepair' 'Win Juicer: reparar Windows' }
        BtnNetReset           = {
            # With what would be lost on this PC: an address, a gateway or a DNS set by hand.
            Start-JuicerGuiTask 'Mirando cómo está puesta tu red…' 'NetWarning' @{} {
                param($r)
                if (Confirm-JuicerGui "$($r.Warn) ¿Seguir?" 'Warning' -YesText 'Restablecer') { Start-JuicerModuleWindow 'Invoke-JuicerNetworkReset' 'Win Juicer: restablecer la red' }
            } -First -Quiet
        }
        BtnWuReset            = {
            if (Confirm-JuicerGui "$(Get-JuicerUpdateResetWarning) ¿Seguir?" 'Warning' -YesText 'Restablecer') {
                Start-JuicerModuleWindow 'Invoke-JuicerUpdateReset' 'Win Juicer: restablecer Windows Update'
            }
        }
        BtnRestorePoint       = { Start-JuicerGuiTask 'Creando punto de restauración…' 'Restore' @{} { param($r) Show-JuicerGuiMessage $r.Rp.Message | Out-Null } }
        BtnUndoChecked        = {
            $ids = @(Get-JuicerCheckedTags $script:Gui.UndoChecks)
            if ($ids.Count -eq 0) { Set-JuicerGuiStatus 'Marca primero los cambios que quieras deshacer, o pulsa «Deshacer todo».'; return }
            Invoke-JuicerGuiUndoSome $ids
        }
        BtnUndoAll            = {
            if ((Read-JuicerJournalSafe).Count -eq 0) { return }
            # Which of its tasks are on is asked to Windows, which can take a second: not here.
            Start-JuicerGuiTask 'Mirando qué hay que deshacer…' 'ActiveTasks' @{} { param($r) Invoke-JuicerGuiUndoAll @($r.Tasks) } -First -Quiet -Key 'deshacer todo|antes'
        }
        # Its tasks and its folders are looked up in the background too, before asking anything.
        BtnRemoveJuicer       = { Start-JuicerGuiTask 'Mirando qué hay que quitar…' 'UninstallPlan' @{} { param($r) Invoke-JuicerGuiUninstall $r } }
    }
    $script:Gui.Handlers = $h
    foreach ($name in $h.Keys) {
        $c[$name].Add_Click({
                try {
                    & $script:Gui.Handlers[$this.Name]
                } catch {
                    Write-JuicerLog "Error en $($this.Name): $_"
                    Show-JuicerGuiMessage "Algo falló: $_" 'Error' | Out-Null
                }
            })
    }
    $c.CancelTask.Add_Click({ Stop-JuicerGuiTask })
    $c.HomeScroll.Add_SizeChanged({ Set-JuicerGuiHomeLayout $this.ActualWidth })
    # Its lines are placed for a width: with another one, they are drawn again.
    $c.GameTrendChart.Add_SizeChanged({ if ($_.WidthChanged) { Show-JuicerGuiTrendChart } })
    $c.SearchBox.Add_TextChanged({ Set-JuicerGuiSearch })
    # Another list to look through: the pane follows the mouse again.
    $c.TweakSearch.Add_TextChanged({ Set-JuicerGuiDetailPin $false; Set-JuicerGuiTweakFilter })
    $c.TweakLevel.Add_SelectionChanged({ Set-JuicerGuiDetailPin $false; Set-JuicerGuiTweakFilter })
    $c.TweakShow.Add_SelectionChanged({ Set-JuicerGuiDetailPin $false; Set-JuicerGuiTweakFilter })
    $c.ChkUpkeep.Add_Click({
            if ($script:Gui.SettingUpkeep) { return }
            $on = [bool]$script:Gui.C.ChkUpkeep.IsChecked
            Start-JuicerGuiTask $(if ($on) { 'Activando el mantenimiento de juegos…' } else { 'Quitando el mantenimiento de juegos…' }) 'Upkeep' @{ On = $on } -Key 'mantener' -Failed { Set-JuicerGuiUpkeep (-not $script:Gui.C.ChkUpkeep.IsChecked) } -Done {
                param($r)
                Set-JuicerGuiUpkeep ([bool]$r.Upkeep)
                Set-JuicerGuiStatus $(if ($r.Upkeep) { 'Activado: los juegos que instales se optimizarán solos al iniciar sesión.' } else { 'Mantenimiento de juegos quitado.' })
            }
        })
    foreach ($name in 'MonitorMode', 'MonitorOled', 'PacerEngine') {
        $c[$name].Add_DropDownClosed({ Invoke-JuicerGuiPacerChoice $this.Name })
        $c[$name].Add_LostKeyboardFocus({ if (-not $this.IsDropDownOpen) { Invoke-JuicerGuiPacerChoice $this.Name } })
    }
    # Over a closed list the wheel moves the page, as everywhere else: one that has just been used would
    # change what is chosen in it.
    foreach ($name in 'MonitorMode', 'MonitorOled', 'PacerEngine', 'FrameSeconds', 'GameCalSeconds', 'DnsCombo', 'FineGpuTool') {
        $c[$name].Add_PreviewMouseWheel({
                if ($this.IsDropDownOpen) { return }
                $_.Handled = $true
                $wheel = New-Object System.Windows.Input.MouseWheelEventArgs $_.MouseDevice, $_.Timestamp, $_.Delta
                $wheel.RoutedEvent = ('System.Windows.UIElement' -as [type])::MouseWheelEvent
                $wheel.Source = $this
                $this.Parent.RaiseEvent($wheel)
            })
    }
    # The game page: each control applies at once, unless it is the page
    # being drawn.
    $c.GamePacerOn.Add_Click({ if (-not $script:Gui.SettingPage) { Start-JuicerGuiGameAction $(if ($script:Gui.C.GamePacerOn.IsChecked) { 'PacerOn' } else { 'PacerOff' }) } })
    $c.GameFluidez.Add_Checked({ if (-not $script:Gui.SettingPage) { Start-JuicerGuiGameAction 'Prioridad' 'Fluidez' } })
    $c.GameLatencia.Add_Checked({ if (-not $script:Gui.SettingPage) { Start-JuicerGuiGameAction 'Prioridad' 'Latencia' } })
    $c.GameRateAuto.Add_Checked({ if (-not $script:Gui.SettingPage) { Start-JuicerGuiGameAction 'Fps' 0 } })
    $c.GameRateManual.Add_Checked({ if (-not $script:Gui.SettingPage) { [void]$script:Gui.C.GameFps.Focus(); Show-JuicerGuiFpsHint } })
    $c.GameRateManual.Add_Unchecked({ if (-not $script:Gui.SettingPage) { Show-JuicerGuiFpsHint } })
    $c.GameFps.Add_TextChanged({ if (-not $script:Gui.SettingPage) { Show-JuicerGuiFpsHint } })
    $c.GameGpuOn.Add_Click({ if (-not $script:Gui.SettingPage) { Start-JuicerGuiGameAction $(if ($script:Gui.C.GameGpuOn.IsChecked) { 'GpuOn' } else { 'GpuOff' }) } })
    $c.GamePrioOn.Add_Click({ if (-not $script:Gui.SettingPage) { Start-JuicerGuiGameAction $(if ($script:Gui.C.GamePrioOn.IsChecked) { 'PrioOn' } else { 'PrioOff' }) } })
    $c.GamePrudent.Add_Click({ if (-not $script:Gui.SettingPage) { Start-JuicerGuiGameAction 'Prudente' ([bool]$script:Gui.C.GamePrudent.IsChecked) } })
    $c.GameSearch.Add_TextChanged({ Set-JuicerGuiGallerySearch })
    $c.ChkAdvanced.Add_Click({
            if ($script:Gui.SettingAdvanced) { return }
            $on = [bool]$script:Gui.C.ChkAdvanced.IsChecked
            Set-JuicerGuiAdvanced $on
            try { Save-JuicerUiPrefs @{ Advanced = $on } } catch { Write-JuicerLog "No se pudo guardar la preferencia de la ventana: $_" }
            if ($on) {
                $script:Gui.C.Tabs.SelectedItem = $script:Gui.C.TabAjustes
                Set-JuicerGuiStatus 'Modo avanzado: elige una a una las optimizaciones; a la derecha, qué cambia exactamente cada una.'
            }
        })
    $c.Tabs.Add_SelectionChanged({
            # $_ is the event: the ComboBox inside a tab raises it too.
            if ($_.OriginalSource -ne $script:Gui.C.Tabs -or -not $script:Gui.Ready) { return }
            Open-JuicerGuiTab $script:Gui.C.Tabs.SelectedItem
        })
}

# What a tab needs when it comes on screen: its list the first time, and what may have changed since.
function Open-JuicerGuiTab {
    param($Tab)
    $c = $script:Gui.C
    if ($Tab -eq $c.TabDebloat -and -not $script:Gui.DebloatLoaded) { Start-JuicerGuiDebloat }
    elseif ($Tab -eq $c.TabInstalar -and $null -eq $script:Gui.Installed) { Start-JuicerGuiInstalled }
    elseif ($Tab -eq $c.TabInicio -and -not $script:Gui.StartupLoaded) { Start-JuicerGuiStartupList }
    elseif ($Tab -eq $c.TabJuegos -and -not $script:Gui.GamesLoaded) { Start-JuicerGuiGames }
    # The covers that were left for want of internet: another try, once its time has passed.
    elseif ($Tab -eq $c.TabJuegos -and $script:Gui.CoversOfflineUntil) { Start-JuicerGuiCovers }
    elseif ($Tab -eq $c.TabAjusteFino -and -not $script:Gui.FineLoaded) { Start-JuicerGuiFineTune }
    elseif ($Tab -eq $c.TabDeshacer) { Show-JuicerGuiUndo }
    elseif ($Tab -eq $c.TabHome) { Show-JuicerGuiHome }
}

# --- Simple, or every option --------------------------------------------------------

function Get-JuicerUiPrefsPath { Join-Path (Get-JuicerHome) 'interfaz.json' }

# Advanced (the mode), GameIntroSeen (the first-visit explainer of the game page was dismissed),
# NewsSeen (the heading of the newest entry of NOVEDADES.md already told) and Window (Left, Top, Width,
# Height, Maximized).
function Read-JuicerUiPrefs {
    $p = Get-JuicerUiPrefsPath
    $prefs = @{ Advanced = $false; Window = $null; GameIntroSeen = $false; NewsSeen = '' }
    if (Test-Path -LiteralPath $p) {
        try {
            $d = ConvertTo-JuicerHashtable (Read-JuicerText $p | ConvertFrom-Json)
            $prefs.Advanced = [bool]$d.Advanced
            $prefs.NewsSeen = [string]$d.NewsSeen
            $prefs.GameIntroSeen = [bool]$d.GameIntroSeen
            if ($d.Window -is [hashtable]) { $prefs.Window = $d.Window }
        } catch {
            Write-JuicerLog "interfaz.json dañado, se ignora: $_"
        }
    }
    $prefs
}

# Changes the preferences given, keeping the rest.
function Save-JuicerUiPrefs {
    param([hashtable]$Prefs)
    $all = Read-JuicerUiPrefs
    foreach ($k in $Prefs.Keys) { $all[$k] = $Prefs[$k] }
    # The page of a game reads it from another thread: never half written.
    Write-JuicerTextAtomic (Get-JuicerUiPrefsPath) (ConvertTo-JuicerJson $all)
}

# Where the window opens: the size it had last time, never bigger than the
# screen (a 1366x768 laptop at 125 % has 1093x614), and the place it had if
# that place is still on a screen. Areas are @{ Left; Top; Width; Height }.
function Get-JuicerWindowPlacement {
    param([hashtable]$Saved, [hashtable]$WorkArea, [hashtable]$Screens, [double]$Width = 1220, [double]$Height = 800, [double]$MinWidth = 960, [double]$MinHeight = 620)
    $w = $Width; $h = $Height
    if ($Saved -and [double]$Saved.Width -ge 600 -and [double]$Saved.Height -ge 400) { $w = [double]$Saved.Width; $h = [double]$Saved.Height }
    $w = [Math]::Min($w, $WorkArea.Width); $h = [Math]::Min($h, $WorkArea.Height)
    $out = @{ Width = $w; Height = $h; MinWidth = [Math]::Min($MinWidth, $w); MinHeight = [Math]::Min($MinHeight, $h); Manual = $false; Left = 0; Top = 0; Maximized = [bool]($Saved -and $Saved.Maximized) }
    if ($Saved -and $null -ne $Saved.Left -and $null -ne $Saved.Top -and $Screens) {
        $l = [double]$Saved.Left; $t = [double]$Saved.Top
        # At least its title bar on some screen, so it can always be dragged back.
        $onScreen = $l + 120 -le $Screens.Left + $Screens.Width -and $l + $w - 120 -ge $Screens.Left -and $t -ge $Screens.Top - 4 -and $t + 40 -le $Screens.Top + $Screens.Height
        if ($onScreen) { $out.Manual = $true; $out.Left = $l; $out.Top = $t }
    }
    $out
}

function Set-JuicerGuiPlacement {
    param($Window)
    $sp = 'System.Windows.SystemParameters' -as [type]
    $wa = $sp::WorkArea
    $saved = $null
    try { $saved = (Read-JuicerUiPrefs).Window } catch { Write-JuicerLog "Sin preferencias de la ventana: $_" }
    $pl = Get-JuicerWindowPlacement $saved @{ Left = $wa.Left; Top = $wa.Top; Width = $wa.Width; Height = $wa.Height } @{ Left = $sp::VirtualScreenLeft; Top = $sp::VirtualScreenTop; Width = $sp::VirtualScreenWidth; Height = $sp::VirtualScreenHeight } $Window.Width $Window.Height $Window.MinWidth $Window.MinHeight
    $Window.MinWidth = $pl.MinWidth; $Window.MinHeight = $pl.MinHeight
    $Window.Width = $pl.Width; $Window.Height = $pl.Height
    if ($pl.Manual) { $Window.WindowStartupLocation = 'Manual'; $Window.Left = $pl.Left; $Window.Top = $pl.Top }
    if ($pl.Maximized) { $Window.WindowState = 'Maximized' }
}

function Save-JuicerGuiPlacement {
    param($Window)
    $max = $Window.WindowState -eq 'Maximized'
    $b = if ($max) { $Window.RestoreBounds } else { $null }
    $place = if ($b -and -not $b.IsEmpty) { @{ Left = $b.Left; Top = $b.Top; Width = $b.Width; Height = $b.Height } } else { @{ Left = $Window.Left; Top = $Window.Top; Width = $Window.ActualWidth; Height = $Window.ActualHeight } }
    $place.Maximized = $max
    Save-JuicerUiPrefs @{ Window = $place }
}


# Keys: Esc goes back from a game's page, Ctrl+F searches in the tab that
# has a search box, F5 reads the tab again.
function Invoke-JuicerGuiKey {
    param([string]$Key, [bool]$Control, $Source)
    $c = $script:Gui.C
    $tab = $c.Tabs.SelectedItem
    # With a list open, Esc and Enter are the list's: closing it, or choosing from it.
    $kind = if ($null -ne $Source) { $Source.GetType().Name } else { '' }
    if ($kind -eq 'ComboBoxItem' -or ($kind -eq 'ComboBox' -and $Source.IsDropDownOpen)) { return $false }
    # Enter in a box with its button beside is pressing the button, if it is on. On a closed list of the
    # frame pacer, choosing what it shows.
    if ($Key -in 'Return', 'Enter' -and $null -ne $Source) {
        if ($Source -eq $c.MonitorMode -or $Source -eq $c.MonitorOled -or $Source -eq $c.PacerEngine) { [void](Invoke-JuicerGuiPacerChoice $Source.Name); return $true }
        $button = if ($Source -eq $c.GameFps) { 'BtnGameFpsSet' } elseif ($Source -eq $c.ShieldWeb) { 'BtnShieldBlock' } else { '' }
        if (-not $button -or -not $c[$button].IsEnabled) { return $false }
        $press = $script:Gui.Handlers[$button]
        [void](& $press)
        return $true
    }
    # Esc in a search box with something typed clears it, and shows everything again.
    if ($Key -eq 'Escape' -and $null -ne $Source -and ($Source -eq $c.GameSearch -or $Source -eq $c.TweakSearch -or $Source -eq $c.SearchBox) -and $Source.Text) { $Source.Text = ''; return $true }
    if ($Key -eq 'Escape' -and $tab -eq $c.TabJuegos -and $c.GamePage.Visibility -eq 'Visible') { Close-JuicerGuiGame; return $true }
    if ($Control -and $Key -eq 'F') {
        $box = $null
        if ($tab -eq $c.TabJuegos) { Close-JuicerGuiGame | Out-Null; $box = $c.GameSearch }
        elseif ($tab -eq $c.TabAjustes) { $box = $c.TweakSearch }
        elseif ($tab -eq $c.TabInstalar) { $box = $c.SearchBox }
        if ($box) { [void]$box.Focus(); $box.SelectAll(); return $true }
        return $false
    }
    if ($Key -eq 'F5') {
        # Its turn comes after what is under way, and pressed several times it is once.
        if (-not $script:Gui.Ready) { return $true }
        if ($tab -eq $c.TabJuegos) { Start-JuicerGuiGameSetup 'Refresh' }
        elseif ($tab -eq $c.TabAjustes -or $tab -eq $c.TabMantenimiento) { Start-JuicerGuiSnapshotRefresh -Changes }
        elseif ($tab -eq $c.TabEquipo) { Start-JuicerGuiAudit }
        elseif ($tab -eq $c.TabInstalar) { Start-JuicerGuiInstalled }
        elseif ($tab -eq $c.TabInicio) { Start-JuicerGuiStartupList }
        elseif ($tab -eq $c.TabDebloat) { Start-JuicerGuiDebloat }
        elseif ($tab -eq $c.TabAjusteFino) { Start-JuicerGuiFineTune }
        elseif ($tab -eq $c.TabDeshacer) { Show-JuicerGuiUndo }
        elseif ($tab -eq $c.TabHome) { Show-JuicerGuiHome; Start-JuicerGuiReady }
        # «No hacemos» has nothing to read again.
        elseif ($tab -ne $c.TabMitos) { return $false }
        return $true
    }
    $false
}

# The tabs only someone who wants to choose setting by setting needs. The
# simple window keeps Empezar, Equipo, Juegos and Deshacer.
$script:AdvancedTabs = @('TabAjustes', 'TabInicio', 'TabDebloat', 'TabInstalar', 'TabMantenimiento', 'TabAjusteFino', 'TabMitos')

function Set-JuicerGuiAdvanced {
    param([bool]$On)
    $c = $script:Gui.C
    $script:Gui.Advanced = $On
    foreach ($t in $script:AdvancedTabs) { $c[$t].Visibility = $(if ($On) { 'Visible' } else { 'Collapsed' }) }
    $c.AdvancedGames.Visibility = $(if ($On) { 'Visible' } else { 'Collapsed' })
    if (-not $On -and $script:AdvancedTabs -contains [string]$c.Tabs.SelectedItem.Name) { $c.Tabs.SelectedItem = $c.TabHome }
    $script:Gui.SettingAdvanced = $true
    try { $c.ChkAdvanced.IsChecked = $On } finally { $script:Gui.SettingAdvanced = $false }
}

# «Listo para jugar» and the protection beside the cards when there is room for the two columns, and
# under them when there is not. Width: what Empezar has.
function Set-JuicerGuiHomeLayout {
    param([double]$Width)
    $side = $script:Gui.C.HomeSide
    $grid = 'System.Windows.Controls.Grid' -as [type]
    if ($Width -ge 1060) {
        $grid::SetRow($side, 1)
        $grid::SetColumn($side, 1)
        $side.Width = 386
        $side.Margin = '14,0,0,0'
    } else {
        $grid::SetRow($side, 2)
        $grid::SetColumn($side, 0)
        $side.Width = [double]::NaN
        $side.Margin = '0'
    }
}

# What this version brings, told once: the first time it is opened. News is what Get-JuicerNews gives and
# Seen the heading of the newest entry already told (NewsSeen, in interfaz.json). First is the very first time
# Win Juicer is opened on this PC: then nothing is told, because what has changed since a version somebody
# never had says nothing to them, and it would push down the button they came for.
# @{ Title; Text (the first lines of the newest entry); All (every entry not told yet); More }, or $null.
function Get-JuicerGuiNews {
    param([object[]]$News, [string]$Seen, [bool]$First)
    if ($First) { return $null }
    $new = @(Select-JuicerUnseenNews $News $Seen)
    if ($new.Count -eq 0) { return $null }
    $lines = @($new[0].Lines)
    @{
        Title = "Novedades del $($new[0].Title)"
        Text = (@($lines | Select-Object -First 3 | ForEach-Object { "· $_" }) -join "`n")
        All = "Novedades de Win Juicer`n`n" + (@(Format-JuicerNews $new -Max $new.Count) -join "`n")
        More = ($new.Count -gt 1 -or $lines.Count -gt 3)
    }
}

# Reads them, before the window is on screen: the card must not push everything down later.
function Read-JuicerGuiNews {
    param([hashtable]$Prefs)
    $news = @(Get-JuicerNews | Where-Object { $_ })
    if ($news.Count -eq 0) { return }
    $script:Gui.NewsTitle = [string]$news[0].Title
    # An older version kept its size on closing, and the journal is there even if the window never was.
    $first = -not (Test-Path -LiteralPath (Get-JuicerUiPrefsPath)) -and (Read-JuicerJournalSafe).Count -eq 0
    $script:Gui.News = Get-JuicerGuiNews $news ([string]$Prefs.NewsSeen) $first
}

function Show-JuicerGuiNews {
    $c = $script:Gui.C
    $n = $script:Gui.News
    $c.NewsCard.Visibility = $(if ($n) { 'Visible' } else { 'Collapsed' })
    if (-not $n) { return }
    $c.NewsTitle.Text = $n.Title
    $c.NewsText.Text = $n.Text
    $c.BtnNewsAll.Visibility = $(if ($n.More) { 'Visible' } else { 'Collapsed' })
}

# The window is on screen, so they are told: they do not come out again.
function Save-JuicerGuiNewsSeen {
    $title = [string]$script:Gui.NewsTitle
    if (-not $title) { return }
    try {
        if ((Read-JuicerUiPrefs).NewsSeen -ne $title) { Save-JuicerUiPrefs @{ NewsSeen = $title } }
    } catch {
        Write-JuicerLog "No se pudo recordar qué novedades se han visto: $_"
    }
}

# The four cards of Empezar, with what is known so far.
function Show-JuicerGuiHome {
    $c = $script:Gui.C
    if ($script:Gui.Ready) {
        try {
            $short = Format-JuicerHardwareShort $script:Gui.Hw
            $c.HomeHw.Text = $(if ($short) { "Tu equipo: $short" } else { 'Tu equipo: no se ha podido leer entero; lo demás funciona igual.' })
            $c.HomeHw.ToolTip = New-JuicerTip @(Format-JuicerHardwareSummary $script:Gui.Hw)
        } catch {
            $c.HomeHw.Text = 'Tu equipo: no se ha podido leer entero; lo demás funciona igual.'
        }
        $pending = @(Get-JuicerHomeSelection @(Get-JuicerCatalog) $script:Gui.Snapshot.States $script:Gui.Advice)
        $c.HomeOptimizeNote.Text = if ($pending.Count -gt 0) {
            "$(if ($pending.Count -eq 1) { 'Hay 1 ajuste que conviene' } else { "Hay $($pending.Count) ajustes que convienen" }) a tu equipo sin aplicar. Antes se intenta crear un punto de restauración, y cada ajuste se puede deshacer."
        } else {
            $left = Get-JuicerGuiNothingLeft @(Get-JuicerCatalog) $script:Gui.Snapshot.States $script:Gui.Advice
            "$(if ($left.All) { '✓ ' })$($left.Text)"
        }
        $c.BtnHomeOptimize.Content = $(if ($pending.Count -gt 0) { 'Optimizar ahora' } elseif ($left.All) { 'Todo aplicado ✓' } else { 'Nada que aplicar' })
        Set-JuicerGuiButton 'BtnHomeOptimize' ($pending.Count -gt 0) 'No queda nada recomendado por aplicar.'
    }
    $games = @($script:Gui.Games | Where-Object { -not $_.Hidden })
    if ($script:Gui.GamesLoaded -and $games.Count -gt 0) {
        $c.HomeGamesNote.Text = '{0}, {1}. Pulsa uno para elegir fluidez o latencia, o optimízalos todos de una vez.' -f (Format-JuicerCount $games.Count 'juego encontrado' 'juegos encontrados'), (Format-JuicerCount @($games | Where-Object { $_.Fps }).Count 'optimizado')
    }
    $f = @($script:Gui.Findings)
    if ($f.Count -eq 0 -and $script:Gui.AuditRunning) { $c.HomeAuditNote.Text = 'Revisando tu PC…' }
    if ($f.Count -gt 0) {
        $bad = @($f | Where-Object { $_.Severity -in 'Alto', 'Medio' })
        $c.HomeAuditNote.Text = if ($bad.Count -gt 0) { $(if ($bad.Count -eq 1) { 'Ha encontrado 1 cosa que conviene arreglar: dice dónde y cómo.' } else { "Ha encontrado $($bad.Count) cosas que conviene arreglar: cada una dice dónde y cómo." }) } else { '✓ No ha encontrado nada importante en tu equipo.' }
    }
    # What Windows has undone: shown only when something has been.
    $drift = @($script:Gui.Snapshot.Drift | Where-Object { $_ })
    $sum = Format-JuicerDriftSummary $drift
    $c.DriftCard.Visibility = $(if ($drift.Count -gt 0) { 'Visible' } else { 'Collapsed' })
    if ($drift.Count -gt 0) {
        $c.DriftTitle.Text = $sum.Title
        # OnlyNew: Windows has undone nothing; this version does more in something already applied.
        $c.DriftNote.Text = "$($sum.Note) $(if ($sum.OnlyNew) { 'Pulsa para poner lo que falta' } else { 'Pulsa para aplicarlo otra vez' }), con las mismas confirmaciones de siempre."
        $c.BtnDriftReapply.Content = $(if ($sum.OnlyNew) { 'Completarlos' } else { 'Volver a aplicarlos' })
        $c.DriftList.Text = $sum.Lines -join "`n"
    }
    Set-JuicerGuiButton 'BtnDriftReapply' ($drift.Count -gt 0)
    Show-JuicerGuiReady
    # Not @(…): the journal comes back as one list, and @() would count it as one.
    $n = (Read-JuicerJournalSafe).Count
    Set-JuicerGuiButton 'BtnHomeUndo' ($n -gt 0) 'No hay cambios de Win Juicer que deshacer.'
    $c.HomeUndoNote.Text = if ($n -gt 0) { $(if ($n -eq 1) { 'Win Juicer ha hecho 1 cambio en este equipo. Puedes deshacerlo aquí o en la pestaña Deshacer.' } else { "Win Juicer ha hecho $n cambios en este equipo. Puedes deshacerlos todos, o uno a uno en la pestaña Deshacer." }) } else { 'Todavía no has cambiado nada. Los ajustes se podrán deshacer; la protección contra contenido adulto y el Mantenimiento, no.' }
}

# The button of a line of «Listo para jugar»: @{ Text; Fix } applies that tweak, @{ Text; Open } opens
# that page of Configuración; $null when there is nothing to press. Only for what is wrong, and a tweak
# only while it is not in place and unless it is one that does not suit this PC. Security
# by virtualization never has one: turning it off is Extremo, and that is decided in Ajustes.
function Get-JuicerGuiReadyAction {
    param([Parameter(Mandatory)][hashtable]$Line, [hashtable]$States, [hashtable]$Advice)
    if ($Line.Ok -or $Line.Key -eq 'vbs') { return $null }
    $fix = [string]$Line.Fix
    if ($fix) {
        $now = if ($States) { $States[$fix] } else { $null }
        $said = if ($Advice) { $Advice[$fix] } else { $null }
        if ($now -and $now.State -in 'Pendiente', 'Parcial' -and -not ($said -and $said.Verdict -eq 'NoRecomendado')) {
            $text = @{ 'reparar.turbo' = 'Quitar el límite'; 'energia.plan' = 'Usar el plan de Win Juicer'; 'juegos.grabacion' = 'Desactivar la grabación' }[$fix]
            return @{ Text = $(if ($text) { $text } else { 'Activar' }); Fix = $fix }
        }
    }
    if ($Line.Open) { return @{ Text = 'Abrir Configuración'; Open = [string]$Line.Open } }
    $null
}

# Apart so that no test opens anything. The page of the advanced screen settings does not exist in
# every version of Windows 10: the one of the screen does.
function Open-JuicerSettingsPage {
    param([Parameter(Mandatory)][string]$Uri)
    if ($Uri -notlike 'ms-settings:*') { return }
    try {
        Start-Process -FilePath $Uri -ErrorAction Stop
    } catch {
        Write-JuicerLog "No se pudo abrir ${Uri}: $_"
        Start-Process -FilePath 'ms-settings:display'
    }
}

# «Listo para jugar»: one line per thing, a tick or a warning with its reason, and the button that puts
# it right if there is one. What could not be read is not in the list, so a card with nothing to say stays hidden.
function Show-JuicerGuiReady {
    $c = $script:Gui.C
    $lines = @($script:Gui.ReadyLines | Where-Object { $_ })
    $c.ReadyCard.Visibility = $(if ($lines.Count -gt 0) { 'Visible' } else { 'Collapsed' })
    $c.ReadyPanel.Children.Clear()
    if ($lines.Count -eq 0) { return }
    $bad = @($lines | Where-Object { -not $_.Ok })
    $c.ReadyTitle.Text = $(if ($bad.Count -eq 0) { '✓ Listo para jugar' } else { "Listo para jugar: $(Format-JuicerCount $bad.Count 'cosa por mirar' 'cosas por mirar')" })
    foreach ($l in $lines) {
        $row = New-JuicerUi StackPanel @{ Margin = '0,2,0,2' }
        # Info lines (security by virtualization) are context, not a verdict: a neutral mark, never counted above.
        $mark = $(if ($l.Info) { 'ℹ' } elseif ($l.Ok) { '✓' } else { '⚠' })
        $markColor = $(if ($l.Info) { '#9A9AA5' } elseif ($l.Ok) { '#4CC38A' } else { '#F5B400' })
        [void]$row.Children.Add((New-JuicerUi TextBlock @{ Text = ('{0} {1}' -f $mark, $l.Title); Foreground = $markColor; TextWrapping = 'Wrap' }))
        $do = Get-JuicerGuiReadyAction $l $script:Gui.Snapshot.States $script:Gui.Advice
        # With a button beside, how to do it by hand (and the name of the tweak inside the program) is not needed.
        $why = $(if ($do -and $do.Fix -and $l.Plain) { [string]$l.Plain } else { [string]$l.Reason })
        if ($why) { [void]$row.Children.Add((New-JuicerUi TextBlock @{ Text = $why; Foreground = '#9A9AA5'; TextWrapping = 'Wrap'; Margin = '18,0,0,0' })) }
        if ($do) {
            $btn = New-JuicerUi Button @{ Content = $do.Text; Tag = $(if ($do.Fix) { $do.Fix } else { $do.Open }); HorizontalAlignment = 'Left'; Margin = '18,4,0,6' }
            Set-JuicerUiName $btn "$($do.Text): $($l.Title)"
            if ($do.Fix) { $btn.Add_Click({ Invoke-JuicerGuiApply @([string]$this.Tag) }) } else { $btn.Add_Click({ Open-JuicerSettingsPage ([string]$this.Tag) }) }
            [void]$row.Children.Add($btn)
        }
        [void]$c.ReadyPanel.Children.Add($row)
    }
}

# Optimizar ahora: what is recommended for this PC, without the Extreme
# level, with a restore point first, after one plain question.
function Invoke-JuicerGuiHomeOptimize {
    if (-not $script:Gui.Ready) { Show-JuicerGuiMessage 'Espera un momento: Win Juicer todavía está leyendo tu equipo.' | Out-Null; return }
    $ids = @(Get-JuicerHomeSelection @(Get-JuicerCatalog) $script:Gui.Snapshot.States $script:Gui.Advice)
    if ($ids.Count -eq 0) {
        Show-JuicerGuiMessage (Get-JuicerGuiNothingLeft @(Get-JuicerCatalog) $script:Gui.Snapshot.States $script:Gui.Advice).Text | Out-Null
        return
    }
    $catalog = @(Get-JuicerCatalog)
    $tweaks = @($ids | ForEach-Object { $id = $_; $catalog | Where-Object { $_.Id -eq $id } | Select-Object -First 1 })
    if (-not (Confirm-JuicerGui (Format-JuicerApplyConfirm $tweaks -SystemRestoreOff:([bool]$script:Gui.Snapshot.SystemRestoreOff)) -YesText 'Aplicar')) { return }
    # The card of the last one would be read as this one's.
    $script:Gui.LastRun = $null
    Show-JuicerGuiHomeResult
    Start-JuicerGuiTask 'Optimizando Windows…' 'Run' @{ Ids = $ids; RestorePoint = $true } { param($r) Complete-JuicerGuiRun $r } -Key 'optimizar'
}

function Select-JuicerGuiTweaks {
    param([string]$Mode)
    $ids = Get-JuicerSelection $Mode @(Get-JuicerCatalog) $script:Gui.Snapshot.States $script:Gui.Advice
    foreach ($k in $script:Gui.Checks.Keys) {
        $cb = $script:Gui.Checks[$k]
        if ($cb.IsEnabled) { $cb.IsChecked = ($ids -contains $k) }
    }
    # Through the filter: «Sólo los seleccionados» follows the new selection.
    Set-JuicerGuiTweakFilter
    $label = @{ Recomendado = 'lo recomendado para este equipo'; Seguro = 'el perfil Seguro'; Rendimiento = 'el perfil Rendimiento'; Extremo = 'el perfil Extremo' }[$Mode]
    if ($label) { Set-JuicerGuiStatus "Seleccionado ${label}: $(Format-JuicerCount $ids.Count 'ajuste') por aplicar." } else { Set-JuicerGuiStatus 'Selección vacía.' }
}

function Invoke-JuicerGuiWinget {
    param([string]$Action)
    if (-not (Test-JuicerWinget)) { Show-JuicerGuiMessage 'winget no está disponible. Instala o actualiza «Instalador de aplicación» desde Microsoft Store.' 'Warning' | Out-Null; return }
    $ids = @()
    if ($Action -ne 'upgrade') {
        $ids = Get-JuicerCheckedTags $script:Gui.InstallChecks
        if ($ids.Count -eq 0) { Show-JuicerGuiMessage 'No hay ningún programa seleccionado.' | Out-Null; return }
        # All of them by name: some may be hidden by the search.
        $names = @($ids | ForEach-Object { [string]$script:Gui.InstallChecks[$_].App.Name } | Sort-Object)
        $verbs = if ($Action -eq 'uninstall') { @('desinstalará', 'desinstalarán', 'Desinstalar') } else { @('instalará', 'instalarán', 'Instalar') }
        $what = if ($names.Count -eq 1) { "Se $($verbs[0]) 1 programa" } else { "Se $($verbs[1]) $($names.Count) programas" }
        # Win Juicer does not bring back a program it uninstalls: Enter alone must not do it.
        if (-not (Confirm-JuicerGui "${what}:" $(if ($Action -eq 'uninstall') { 'Warning' } else { 'Question' }) -YesText $verbs[2] -List $names)) { return }
    }
    Start-JuicerWinget $Action $ids
    Set-JuicerGuiStatus 'winget trabaja en su propia ventana. Cuando acabe, pulsa «Ver lo instalado».'
}

# Tells the person the journal is corrupt and, if a good copy exists, offers it. Whatever they
# answer, the window carries on (Ready is already on): with an empty Undo list if not restored.
function Resolve-JuicerGuiJournal {
    param([hashtable]$R)
    if (-not $R.JournalError) { return }
    # Another program had it open: it is not damaged, there is nothing to restore, and that is what it says.
    if ($R.JournalKind -eq 'Ocupado') {
        Write-JuicerLog "Diario ocupado al abrir la ventana: $($R.JournalError)"
        Show-JuicerGuiMessage $R.JournalError 'Warning' | Out-Null
        Show-JuicerGuiUndo
        Start-JuicerGuiSnapshotRefresh
        return
    }
    Write-JuicerLog "Diario dañado al abrir la ventana: $($R.JournalError)"
    $restored = $false
    if ($R.JournalBackup) {
        if (Confirm-JuicerGui "El diario de cambios de Win Juicer está dañado: sin él no se pueden deshacer los ajustes ya aplicados.`n`nHay una copia del diario anterior. ¿La restauro? El diario dañado queda aparte (diario.dañado.json), sin borrarlo. Si la copia es un paso más antigua, olvidará el último cambio guardado." 'Warning' -YesText 'Restaurar la copia' -NoText 'Ahora no') {
            $res = Restore-JuicerJournal
            $restored = [bool]$res.Ok
            Show-JuicerGuiMessage $res.Message $(if ($restored) { 'Information' } else { 'Warning' }) | Out-Null
        }
    } else {
        Show-JuicerGuiMessage "El diario de cambios de Win Juicer está dañado y no hay una copia que recuperar.`n`nSigo con la lista de «Deshacer» vacía. No lo borres (está en $(Get-JuicerJournalPath)): guarda el estado original de cada ajuste. Mientras esté dañado, Win Juicer no aplicará cambios nuevos, para no perder cómo estaba todo." 'Warning' | Out-Null
    }
    Show-JuicerGuiUndo
    # The snapshot was read without the journal: read it again with the restored one.
    if ($restored) { Start-JuicerGuiSnapshotRefresh }
}

# What it does on its own every time it opens, one thing behind another: first the copy the protection
# runs from, then the protection itself, and the internet last. Quiet, so the buttons stay usable and
# what is clicked goes ahead of what has not started yet. NoReading: the PC could not be read.
function Start-JuicerGuiBackground {
    param([switch]$NoReading)
    Start-JuicerGuiTask 'Poniendo al día la copia de Program Files…' 'CopyUpdate' @{} $null -Quiet
    Start-JuicerGuiTask 'Revisando la protección…' 'Extras' @{} {
        param($x)
        if ($x.User) {
            $script:Gui.C.HomeUserWarning.Text = Get-JuicerUserMismatchText $x.User
            $script:Gui.C.HomeUserWarning.Visibility = 'Visible'
        }
        if ($x.Shield) { Show-JuicerGuiShield $x.Shield }
        Update-JuicerGuiPendingWatch $x.Pending
        $fixes = @($x.GameFixes | Where-Object { $_.Outcome -in 'Aplicado', 'Deshecho' })
        if ($fixes.Count -gt 0) { Set-JuicerGuiStatus "Puesto al día lo de tus juegos ($(Format-JuicerCount $fixes.Count 'cambio'))." }
        # A change that waited for its game to close and in the end was not made: with its reason.
        $refused = @($x.GameFixes | Where-Object { $_.Outcome -in 'Error', 'NoAplica' -and $_.Message })
        if ($refused.Count -gt 0) { Set-JuicerGuiStatus "$($refused[0].Title). $($refused[0].Message)" }
    } -Quiet
    if (-not $NoReading) {
        Start-JuicerGuiReady @{ Changes = $true }
        Start-JuicerGuiAudit -Quiet
    }
    Start-JuicerGuiTask 'Buscando versiones nuevas…' 'Update' @{} {
        param($x)
        $script:Gui.Update = $x.Update
        if ($x.Update) {
            $script:Gui.C.UpdateNote.Text = $x.Update.Text
            $script:Gui.C.UpdatePanel.ToolTip = New-JuicerTip @($x.Update.Detail, "La orden: $($x.Update.Command)")
            $script:Gui.C.UpdatePanel.Visibility = 'Visible'
        }
    } -Quiet
}

# The first reading of the PC failed: the window says so by itself, and is left usable with what
# there is. The protection is put right all the same.
function Resolve-JuicerGuiInitFailure {
    $script:Gui.Ready = $true
    Show-JuicerGuiHome
    Start-JuicerGuiBackground -NoReading
}

function Complete-JuicerGuiInit {
    param([hashtable]$R)
    $script:Gui.Hw = $R.Hw
    $script:Gui.HwOk = [bool]$R.HwOk
    $script:Gui.Advice = $R.Advice
    $script:Gui.Snapshot = $R.Snapshot
    $script:Gui.ChangesPending = $true
    Show-JuicerGuiTweaks
    Show-JuicerGuiApps
    Show-JuicerGuiUndo
    # Usable from here: the rest (protection, games, review, version check) is background work.
    $script:Gui.Ready = $true
    Show-JuicerGuiHome
    Set-JuicerGuiStatus 'Listo.'
    Start-JuicerGuiBackground
    # A tab opened while the PC was being read is still empty.
    if ($script:Gui.C.Tabs.SelectedItem -and $script:Gui.C.Tabs.SelectedItem -ne $script:Gui.C.TabHome) { Open-JuicerGuiTab $script:Gui.C.Tabs.SelectedItem }
    # Last: the dialog is modal, and what is queued above keeps running behind it.
    Resolve-JuicerGuiJournal $R
}

# --- What Windows shows of the window -------------------------------------------------

# Its icon, and the one of its button in the taskbar: without one, they are PowerShell's. A drop, drawn
# here so there is no file to ship.
function New-JuicerGuiIcon {
    $convert = 'System.Windows.Media.ColorConverter' -as [type]
    $dark = New-Object System.Windows.Media.SolidColorBrush ($convert::ConvertFromString('#1B1B1F'))
    $accent = New-Object System.Windows.Media.SolidColorBrush ($convert::ConvertFromString('#F5B400'))
    $visual = New-Object System.Windows.Media.DrawingVisual
    $draw = $visual.RenderOpen()
    $draw.DrawRoundedRectangle($dark, $null, (New-Object System.Windows.Rect 0, 0, 256, 256), 48, 48)
    $draw.DrawGeometry($accent, $null, ('System.Windows.Media.Geometry' -as [type])::Parse('M 128,30 C 128,30 200,112 200,156 A 72,72 0 1 1 56,156 C 56,112 128,30 128,30 Z'))
    $draw.Close()
    $image = New-Object System.Windows.Media.Imaging.RenderTargetBitmap 256, 256, 96, 96, (('System.Windows.Media.PixelFormats' -as [type])::Pbgra32)
    $image.Render($visual)
    $image.Freeze()
    $image
}

# A dark title bar over a dark window. Windows can only be asked once the window has a handle, and
# nothing that goes wrong here stops it from opening.
function Set-JuicerWindowDark {
    param($Window)
    $Window.Add_SourceInitialized({
            try {
                [void](Set-JuicerDarkTitle (New-Object System.Windows.Interop.WindowInteropHelper $this).Handle)
            } catch {
                Write-Verbose "Barra de título de siempre: $_"
            }
        })
}

# Builds the window and its controls. -NoShow returns it without opening it:
# the tests draw every tab with real controls and close it.
function Show-JuicerGui {
    param([switch]$NoShow)
    # Before there is any window, or the taskbar puts this one with PowerShell's.
    if (-not $NoShow) { Set-JuicerAppIdentity }
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
    $reader = New-Object System.Xml.XmlNodeReader ([xml]$script:GuiXaml)
    $win = ('System.Windows.Markup.XamlReader' -as [type])::Load($reader)
    $script:Gui = @{
        # Sync: what the window and the task that is running tell each other. Closing and Cancel, the window;
        # Mutating (something is being changed right now) and the rest, the task.
        Window = $win; C = @{}; Task = $null
        Sync = [hashtable]::Synchronized(@{ Status = ''; Mutating = $false; Closing = $false; Cancel = $false; Wrote = $false; Loaded = $null; Ended = $null; Step = 0; Steps = 0; CopyDone = $false; ShieldDone = $false; AuditAsked = $false })
        Checks = @{}; AppChecks = @{}; InstallChecks = @{}; UndoChecks = @{}
        Hw = @{ Cpu = @{}; Gpus = @() }; Advice = @{}; Snapshot = @{ States = @{}; Dns = @() }
        Installed = $null; Ready = $false; HwOk = $false; AuditRunning = $false; ChangesPending = $false; DebloatLoaded = $false; StartupLoaded = $false; GamesLoaded = $false; FineLoaded = $false; Findings = @(); Measure = @()
        Queue = (New-Object System.Collections.ArrayList); Spare = $null; NoSpare = $false; Used = (New-Object System.Collections.ArrayList)
        Opened = $false; Closing = $false; UpdateOnClose = $null
        Games = @(); ShowHidden = $false; Covers = @{}; CoverTried = @{}; CoversOfflineUntil = $null; ImageCache = @{}
        Tiles = @{}; Sections = (New-Object System.Collections.ArrayList); GalleryDirty = $false; Game = $null; Page = $null; AppCols = @()
        Off = @{}; Busy = $false; Pending = @(); PendingTimer = $null; LaterTimer = $null; RebootIds = @{}; ExplorerPending = @{}; DetailPinned = $false; Limiter = $null; Chosen = @{}; Tips = @{}
        Shield = $null; LastError = $null; Update = $null; ReadyLines = @(); LastRun = $null; Spoken = $false
        Connection = $null; AuditTrend = ''; News = $null; NewsTitle = ''
    }
    foreach ($n in (Get-JuicerGuiNames)) { $script:Gui.C[$n] = $win.FindName($n) }
    try { $win.Icon = New-JuicerGuiIcon } catch { Write-JuicerLog "Sin icono propio: $_" }
    Set-JuicerWindowDark $win
    $version = Get-JuicerVersion
    $script:Gui.C.VersionNote.Text = "·  $(Format-JuicerVersion $version)"
    if ($version) { $script:Gui.C.VersionNote.ToolTip = "Win Juicer $version" }
    # From code and not in the XAML: before .NET 4.7.1 it does not exist, and there it would stop the window.
    try {
        ('System.Windows.Automation.AutomationProperties' -as [type])::SetLiveSetting($script:Gui.C.Status, 'Polite')
        $script:Gui.Spoken = $true
    } catch {
        Write-Verbose "Sin avisos para lectores de pantalla: $_"
    }
    # An error in a click, a key or a search must not close the window.
    $win.Dispatcher.Add_UnhandledException({
            $_.Handled = $true
            $ex = $_.Exception
            try {
                Write-JuicerLog "Error en la ventana: $ex"
                # The same error often repeats on every tick or click: log it every time, show it once a minute.
                $now = [DateTime]::UtcNow
                if (-not $script:Gui.LastError -or $script:Gui.LastError.Message -ne $ex.Message -or ($now - $script:Gui.LastError.At).TotalSeconds -ge 60) {
                    $script:Gui.LastError = @{ Message = $ex.Message; At = $now }
                    Show-JuicerGuiMessage "Algo ha fallado: $($ex.Message)`n`nLo que se haya aplicado queda en «Deshacer»; los detalles están en el archivo registro.log." 'Error' | Out-Null
                }
            } catch {
                Write-Verbose "Sin poder avisar del error: $_"
            }
        })
    $win.Add_PreviewKeyDown({
            $ctrl = ([string](('System.Windows.Input.Keyboard' -as [type])::Modifiers)) -match 'Control'
            if (Invoke-JuicerGuiKey ([string]$_.Key) $ctrl $_.OriginalSource) { $_.Handled = $true }
        })
    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(150)
    $timer.Add_Tick({ Complete-JuicerGuiTask })
    $script:Gui.Timer = $timer
    # A game with a change waiting is looked at every few seconds, here and
    # cheaply: the work to apply it only starts once the game has closed.
    $watch = New-Object System.Windows.Threading.DispatcherTimer
    $watch.Interval = [TimeSpan]::FromSeconds(5)
    $watch.Add_Tick({ Test-JuicerGuiPendingClosed })
    $script:Gui.PendingTimer = $watch
    # Once, 3 seconds after the last preference clicked (Start-JuicerGuiLater).
    $later = New-Object System.Windows.Threading.DispatcherTimer
    $later.Interval = [TimeSpan]::FromSeconds(3)
    $later.Add_Tick({
            $script:Gui.LaterTimer.Stop()
            if (-not $script:Gui.Closing) { Start-JuicerGuiSnapshotRefresh -Later }
        })
    $script:Gui.LaterTimer = $later
    # Never in the middle of a change: closing takes the task that is running with it.
    $win.Add_Closing({
            # Kept apart: $_ is something else inside a pipeline or a catch.
            $e = $_
            if (-not (Test-JuicerGuiMayClose)) { $e.Cancel = $true; return }
            # The tests build it without putting it on screen: there is no place to remember.
            if ($null -ne $script:Gui.Silent) { return }
            try { Save-JuicerGuiPlacement $script:Gui.Window } catch { Write-JuicerLog "No se pudo recordar el tamaño de la ventana: $_" }
        })
    $win.Add_Closed({ Complete-JuicerGuiClose })
    Register-JuicerGuiHandlers
    Initialize-JuicerGuiMonitorModes
    Show-JuicerGuiMyths
    Show-JuicerGuiUndo
    $prefs = @{ Advanced = $false }
    try { $prefs = Read-JuicerUiPrefs } catch { Write-JuicerLog "Sin preferencias de la ventana: $_" }
    Set-JuicerGuiAdvanced ([bool]$prefs.Advanced)
    try { Read-JuicerGuiNews $prefs } catch { Write-JuicerLog "Sin novedades: $_" }
    Show-JuicerGuiNews
    Show-JuicerGuiHome
    if ($NoShow) {
        $script:Gui.Silent = New-Object System.Collections.ArrayList
        return $script:Gui
    }
    Set-JuicerGuiPlacement $win
    $win.Add_ContentRendered({
            # On screen for real: the console that opened it can close now (see WinJuicer.ps1).
            Send-JuicerWindowSignal $script:Gui.Window
            $script:Gui.Opened = $true
            Save-JuicerGuiNewsSeen
            Start-JuicerGuiTask 'Leyendo el equipo…' 'Init' @{} { param($r) Complete-JuicerGuiInit $r } -Failed { Resolve-JuicerGuiInitFailure }
            # Once: the data folder that somebody else had made, and is not used.
            $aside = Get-JuicerHomeNotice
            if ($aside) { Show-JuicerGuiMessage $aside 'Warning' | Out-Null }
        })
    [void]$win.ShowDialog()
}
