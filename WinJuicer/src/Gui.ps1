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

# --- The window ------------------------------------------------------------------

$script:GuiXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Win Juicer" Width="1220" Height="800" MinWidth="960" MinHeight="620"
        WindowStartupLocation="CenterScreen" Background="#1B1B1F" Foreground="#E8E8E8"
        FontFamily="Segoe UI" FontSize="13">
  <Window.Resources>
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="#E8E8E8"/>
      <Setter Property="Background" Value="#33333C"/>
      <Setter Property="BorderBrush" Value="#46464F"/>
      <Setter Property="Padding" Value="12,6"/>
      <Setter Property="Margin" Value="3"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="1" CornerRadius="4" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#F5B400"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.45"/></Trigger>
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
    </Style>
    <!-- Dark check boxes and option buttons: a white square on a dark window
         is the first thing the eye goes to. Underscores in a name stay
         underscores (no access keys). -->
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="#E8E8E8"/>
      <Setter Property="Margin" Value="2,3"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Grid Background="Transparent">
              <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <Border x:Name="Box" Width="16" Height="16" CornerRadius="3" Background="#2A2A31" BorderBrush="#6E6E78" BorderThickness="1"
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
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ToolTip">
      <Setter Property="Background" Value="#2A2A31"/>
      <Setter Property="Foreground" Value="#E8E8E8"/>
      <Setter Property="BorderBrush" Value="#46464F"/>
      <Setter Property="Padding" Value="10,8"/>
    </Style>
    <!-- The header's colour goes on the header alone: set on the TabItem, the
         whole tab's text would inherit the yellow of the selected one. -->
    <Style TargetType="TabItem">
      <Setter Property="Foreground" Value="#E8E8E8"/>
      <Setter Property="FontSize" Value="14"/>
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
          <ControlTemplate TargetType="Thumb"><Border Background="#4A4A55" CornerRadius="4"/></ControlTemplate>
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
      <Setter Property="Cursor" Value="Hand"/>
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
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Foreground" Value="#6E6E78"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="RadioButton">
      <Setter Property="Foreground" Value="#E8E8E8"/>
      <Setter Property="Margin" Value="2,4"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Grid Background="Transparent">
              <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <Grid VerticalAlignment="{TemplateBinding VerticalContentAlignment}" Margin="0,1,0,1">
                <Ellipse x:Name="Ring" Width="16" Height="16" Fill="#2A2A31" Stroke="#6E6E78" StrokeThickness="1"/>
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
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Field" TargetType="TextBox" BasedOn="{StaticResource {x:Type TextBox}}">
      <Setter Property="Margin" Value="3"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="#1F1F25"/>
      <Setter Property="CornerRadius" Value="10"/>
      <Setter Property="Padding" Value="18,14"/>
      <Setter Property="Margin" Value="0,0,14,14"/>
      <Setter Property="Width" Value="320"/>
    </Style>
    <Style x:Key="CardTitle" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#F5B400"/>
      <Setter Property="FontSize" Value="17"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Margin" Value="0,0,0,4"/>
    </Style>
    <Style x:Key="Tile" TargetType="Button">
      <Setter Property="Cursor" Value="Hand"/>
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
      <Setter Property="Margin" Value="4,2,4,6"/>
    </Style>
    <Style x:Key="Head" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#F5B400"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Margin" Value="2,12,2,4"/>
    </Style>
  </Window.Resources>

  <Grid>
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="*"/>
      <RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>

    <DockPanel Grid.Row="0" Margin="16,12,16,8" LastChildFill="False">
      <StackPanel Orientation="Horizontal" DockPanel.Dock="Left" VerticalAlignment="Center">
        <TextBlock Text="WIN JUICER" FontSize="24" FontWeight="Bold" Foreground="#F5B400"/>
        <TextBlock Text="  exprime Windows, sin humo y con vuelta atrás" FontSize="14" Foreground="#9A9AA5" VerticalAlignment="Bottom" Margin="0,0,0,4"/>
      </StackPanel>
      <CheckBox x:Name="ChkAdvanced" Content="Modo avanzado" DockPanel.Dock="Right" VerticalAlignment="Center" Margin="18,0,0,0" FontSize="14" ToolTip="Para quien sabe lo que toca: añade las pestañas de ajustes uno a uno (con lo que cambia exactamente cada uno), debloat, instalar programas, programas de arranque, ajuste fino y mantenimiento. Se recuerda para la próxima vez."/>
      <StackPanel x:Name="UpdatePanel" Orientation="Horizontal" DockPanel.Dock="Right" VerticalAlignment="Center" Visibility="Collapsed" Margin="16,0,0,0">
        <TextBlock x:Name="UpdateNote" Foreground="#F5B400" VerticalAlignment="Center"/>
        <Button x:Name="BtnUpdateNow" Content="Actualizar ahora" Style="{StaticResource Accent}" ToolTip="Abre PowerShell con la orden publicada (comprueba la huella SHA256 de lo que descarga) y cierra Win Juicer. Pregunta antes."/>
        <Button x:Name="BtnUpdateCopy" Content="Copiar la orden" ToolTip="Cierra Win Juicer y pega la orden en PowerShell"/>
      </StackPanel>
    </DockPanel>

    <TabControl x:Name="Tabs" Grid.Row="1" Margin="12,0,12,0" Background="#26262C" BorderThickness="0" Padding="0">

      <TabItem Header="Empezar" x:Name="TabHome">
        <ScrollViewer VerticalScrollBarVisibility="Auto">
          <StackPanel Margin="26,18,26,18">
            <TextBlock Text="¿Qué quieres hacer?" FontSize="24" FontWeight="SemiBold" Foreground="#E8E8E8"/>
            <TextBlock x:Name="HomeHw" Style="{StaticResource Note}" FontSize="14" Text="Leyendo tu equipo…"/>
            <!-- Only when Win Juicer runs elevated as another account than the one at the screen. -->
            <TextBlock x:Name="HomeUserWarning" Style="{StaticResource Note}" Foreground="#F5B400" MaxWidth="886" HorizontalAlignment="Left" Visibility="Collapsed" Margin="0,6,0,0"/>
            <!-- Only when Windows (a feature update, another tool) has undone something Win Juicer applied. -->
            <Border x:Name="DriftCard" Style="{StaticResource Card}" Width="Auto" MaxWidth="886" HorizontalAlignment="Left" Visibility="Collapsed" Margin="0,10,14,0" BorderBrush="#F5B400" BorderThickness="1">
              <StackPanel>
                <TextBlock x:Name="DriftTitle" Text="Qué ha cambiado" Style="{StaticResource CardTitle}"/>
                <TextBlock x:Name="DriftNote" Style="{StaticResource Note}" Margin="0,0,0,4"/>
                <TextBlock x:Name="DriftList" Style="{StaticResource Note}" Foreground="#E8E8E8" Margin="8,0,0,8"/>
                <Button x:Name="BtnDriftReapply" Content="Volver a aplicarlos" Style="{StaticResource Accent}" HorizontalAlignment="Left" FontSize="14"/>
              </StackPanel>
            </Border>
            <!-- Two by two, the same size, each button at the foot of its card. -->
            <UniformGrid Columns="2" Margin="0,12,0,0" MaxWidth="900" HorizontalAlignment="Left">
              <Border Style="{StaticResource Card}" Width="Auto">
                <DockPanel>
                  <TextBlock DockPanel.Dock="Top" Text="Optimizar Windows" Style="{StaticResource CardTitle}"/>
                  <Button DockPanel.Dock="Bottom" x:Name="BtnHomeOptimize" Content="Optimizar ahora" Style="{StaticResource Accent}" HorizontalAlignment="Left" FontSize="14"/>
                  <TextBlock x:Name="HomeOptimizeNote" Style="{StaticResource Note}" Margin="0,0,0,10" Text="Sólo lo que conviene a tu equipo. Antes intenta crear un punto de restauración, y todo se puede deshacer."/>
                </DockPanel>
              </Border>
              <Border Style="{StaticResource Card}" Width="Auto">
                <DockPanel>
                  <TextBlock DockPanel.Dock="Top" Text="Mis juegos" Style="{StaticResource CardTitle}"/>
                  <Button DockPanel.Dock="Bottom" x:Name="BtnHomeGames" Content="Ver mis juegos" Style="{StaticResource Accent}" HorizontalAlignment="Left" FontSize="14"/>
                  <TextBlock x:Name="HomeGamesNote" Style="{StaticResource Note}" Margin="0,0,0,10" Text="Encuentra tus juegos y les pone un ritmo de fotogramas a la medida de tu monitor: sin tirones y con poca latencia."/>
                </DockPanel>
              </Border>
              <Border Style="{StaticResource Card}" Width="Auto">
                <DockPanel>
                  <TextBlock DockPanel.Dock="Top" Text="Revisar mi PC" Style="{StaticResource CardTitle}"/>
                  <Button DockPanel.Dock="Bottom" x:Name="BtnHomeAudit" Content="Ver el diagnóstico" HorizontalAlignment="Left" FontSize="14"/>
                  <TextBlock x:Name="HomeAuditNote" Style="{StaticResource Note}" Margin="0,0,0,10" Text="Busca lo que frena tu equipo: BIOS, memoria, drivers, discos y temperaturas, y te dice cómo arreglarlo."/>
                </DockPanel>
              </Border>
              <Border Style="{StaticResource Card}" Width="Auto">
                <DockPanel>
                  <TextBlock DockPanel.Dock="Top" Text="Deshacer" Style="{StaticResource CardTitle}"/>
                  <Button DockPanel.Dock="Bottom" x:Name="BtnHomeUndo" Content="Deshacer todo" HorizontalAlignment="Left" FontSize="14"/>
                  <TextBlock x:Name="HomeUndoNote" Style="{StaticResource Note}" Margin="0,0,0,10" Text="¿Algo no te convence? Todo lo que hace Win Juicer se puede deshacer."/>
                </DockPanel>
              </Border>
            </UniformGrid>
            <!-- Read only: what matters for a game, in one glance. Unknown things are left out. -->
            <Border x:Name="ReadyCard" Style="{StaticResource Card}" Width="Auto" MaxWidth="886" HorizontalAlignment="Left" Visibility="Collapsed">
              <StackPanel>
                <TextBlock x:Name="ReadyTitle" Text="Listo para jugar" Style="{StaticResource CardTitle}"/>
                <StackPanel x:Name="ReadyPanel"/>
              </StackPanel>
            </Border>
            <!-- Optional and for good: once on, there is no button to turn it off,
                 and its level and its list of blocked sites only grow. -->
            <Border x:Name="ShieldCard" Style="{StaticResource Card}" Width="Auto" MaxWidth="886" HorizontalAlignment="Left">
              <StackPanel>
                <TextBlock x:Name="ShieldTitle" Text="Protección contra contenido adulto" Style="{StaticResource CardTitle}"/>
                <TextBlock x:Name="ShieldNote" Style="{StaticResource Note}" Margin="0,0,0,8" Text="Bloquea el porno en todo el equipo, en cualquier navegador, app o juego, y cierra los atajos para saltárselo, sin que nada vaya más lento. La estricta, la recomendada si es para dejarlo, también cierra proxies, VPN y Reddit y quita las ventanas privadas. Opcional, y para siempre: una vez activada no se puede desactivar."/>
                <WrapPanel x:Name="ShieldOffPanel">
                  <Button x:Name="BtnShieldOn" Content="Activar la estricta (recomendada)…" Style="{StaticResource Accent}" FontSize="14" Margin="0,3,6,3"/>
                  <Button x:Name="BtnShieldOnSoft" Content="Activar la equilibrada…" FontSize="14"/>
                </WrapPanel>
                <StackPanel x:Name="ShieldOnPanel" Visibility="Collapsed">
                  <WrapPanel>
                    <Button x:Name="BtnShieldUp" Content="Pasar a la estricta…" Style="{StaticResource Accent}" Margin="0,3,6,3"/>
                    <Button x:Name="BtnShieldX" Content="Bloquear X (Twitter)…" Margin="0,3,6,3"/>
                    <Button x:Name="BtnShieldReddit" Content="Bloquear Reddit…" Margin="0,3,6,3"/>
                    <Button x:Name="BtnShieldTumblr" Content="Bloquear Tumblr…" Margin="0,3,6,3"/>
                    <Button x:Name="BtnShieldCheck" Content="Comprobar que funciona" Margin="0,3,6,3"/>
                  </WrapPanel>
                  <DockPanel Margin="0,2,0,0" MaxWidth="560" HorizontalAlignment="Left">
                    <TextBlock DockPanel.Dock="Left" Text="Otra web:" VerticalAlignment="Center" Margin="0,0,8,0"/>
                    <Button x:Name="BtnShieldBlock" DockPanel.Dock="Right" Content="Bloquear para siempre…"/>
                    <TextBox x:Name="ShieldWeb" Style="{StaticResource Field}" MinWidth="200" ToolTip="Una web que bloquear en todo el equipo, para siempre: ejemplo.com, o un enlace"/>
                  </DockPanel>
                  <TextBlock x:Name="ShieldBlocked" Style="{StaticResource Note}" Margin="0,6,0,0"/>
                </StackPanel>
              </StackPanel>
            </Border>
            <TextBlock Style="{StaticResource Note}" Margin="2,10,2,4" MaxWidth="900" HorizontalAlignment="Left" Text="¿Sabes lo que haces? Activa «Modo avanzado», arriba a la derecha: podrás elegir una a una las optimizaciones, ver qué cambia exactamente cada una, guardar tu selección y usar el resto de herramientas."/>
          </StackPanel>
        </ScrollViewer>
      </TabItem>

      <TabItem Header="Equipo" x:Name="TabEquipo">
        <Grid Margin="14,10,14,10">
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
          <WrapPanel Grid.Row="0">
            <Button x:Name="BtnAuditRecommended" Content="Aplicar lo recomendado para este equipo" Style="{StaticResource Accent}"/>
            <Button x:Name="BtnMeasure" Content="Medir antes y después" ToolTip="Arranque, procesos, servicios, memoria y espacio, comparados con la primera medida"/>
            <Button x:Name="BtnMeasureReset" Content="Nueva medida inicial" ToolTip="Empieza la comparación desde ahora"/>
            <Button x:Name="BtnAuditSave" Content="Guardar informe"/>
            <Button x:Name="BtnAudit" Content="Analizar de nuevo"/>
          </WrapPanel>
          <TextBlock Grid.Row="1" Style="{StaticResource Note}" Text="Diagnóstico completo: hardware, BIOS y microcódigo, overclock y estabilidad, gráfica, discos y red. No cambia nada. Lo que necesita la BIOS o un cable no lo arregla ningún programa: cada aviso dice dónde se arregla."/>
          <ScrollViewer Grid.Row="2" VerticalScrollBarVisibility="Auto">
            <StackPanel x:Name="AuditPanel" Margin="0,2,8,0"/>
          </ScrollViewer>
        </Grid>
      </TabItem>

      <TabItem Header="Ajustes" x:Name="TabAjustes">
        <Grid Margin="14,10,14,10">
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
          <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="360"/></Grid.ColumnDefinitions>
          <WrapPanel Grid.Row="0" Grid.ColumnSpan="2">
            <TextBlock Text="Seleccionar:" VerticalAlignment="Center" Margin="2,0,6,0" Foreground="#9A9AA5"/>
            <Button x:Name="BtnSelRecomendado" Content="Para este equipo" Style="{StaticResource Accent}" ToolTip="Lo que conviene a tu hardware, según el diagnóstico"/>
            <Button x:Name="BtnSelSeguro" Content="Seguro" ToolTip="Nada que nadie vaya a echar de menos; incluye las reparaciones"/>
            <Button x:Name="BtnSelRendimiento" Content="Rendimiento" ToolTip="Lo seguro, y lo que cuesta batería, estética o funciones que no todo el mundo usa"/>
            <Button x:Name="BtnSelExtremo" Content="Extremo" ToolTip="Todo, también lo que cuesta seguridad o funciones importantes: cada uno se confirma por separado"/>
            <Button x:Name="BtnSelNinguno" Content="Ninguno"/>
          </WrapPanel>
          <WrapPanel Grid.Row="1" Grid.ColumnSpan="2" Margin="0,2,0,6">
            <TextBlock Text="Buscar:" VerticalAlignment="Center" Margin="2,0,4,0" Foreground="#9A9AA5"/>
            <TextBox x:Name="TweakSearch" Style="{StaticResource Field}" Width="200" ToolTip="Por nombre, por lo que hace, o por su identificador (el de -Aplicar)"/>
            <TextBlock Text="Nivel:" VerticalAlignment="Center" Margin="8,0,4,0" Foreground="#9A9AA5"/>
            <ComboBox x:Name="TweakLevel" Width="130" Margin="3" SelectedIndex="0">
              <ComboBoxItem Content="Todos" Tag=""/>
              <ComboBoxItem Content="Seguro" Tag="1"/>
              <ComboBoxItem Content="Rendimiento" Tag="2"/>
              <ComboBoxItem Content="Extremo" Tag="3"/>
            </ComboBox>
            <TextBlock Text="Mostrar:" VerticalAlignment="Center" Margin="8,0,4,0" Foreground="#9A9AA5"/>
            <ComboBox x:Name="TweakShow" Width="225" Margin="3" SelectedIndex="0">
              <ComboBoxItem Content="Todos" Tag=""/>
              <ComboBoxItem Content="Sin aplicar" Tag="Pendiente"/>
              <ComboBoxItem Content="Aplicados" Tag="Aplicado"/>
              <ComboBoxItem Content="Recomendados para este equipo" Tag="Recomendado"/>
              <ComboBoxItem Content="Sólo los seleccionados" Tag="Marcado"/>
            </ComboBox>
          </WrapPanel>
          <ScrollViewer Grid.Row="2" Grid.Column="0" VerticalScrollBarVisibility="Auto">
            <StackPanel x:Name="TweakList" Margin="0,0,14,0"/>
          </ScrollViewer>
          <!-- What to do with the selection, always in sight under the list. -->
          <DockPanel Grid.Row="3" Grid.ColumnSpan="2" Margin="0,8,0,0">
            <Button x:Name="BtnApply" Content="Aplicar seleccionados" Style="{StaticResource Accent}" DockPanel.Dock="Right" FontSize="14"/>
            <Button x:Name="BtnUndoSelected" Content="Deshacer seleccionados" DockPanel.Dock="Right"/>
            <Button x:Name="BtnSimulate" Content="Simular" DockPanel.Dock="Right" ToolTip="Dice qué cambiaría cada ajuste seleccionado, sin cambiar nada"/>
            <CheckBox x:Name="ChkRestorePoint" Content="Punto de restauración antes" IsChecked="True" DockPanel.Dock="Right" VerticalAlignment="Center" Margin="10,0,12,0" ToolTip="Antes de aplicar, un punto de restauración de Windows: la red de seguridad por si algo saliera mal"/>
            <TextBlock x:Name="TweakCount" Foreground="#F5B400" VerticalAlignment="Center" Margin="2,0,8,0" TextTrimming="CharacterEllipsis"/>
          </DockPanel>
          <Border Grid.Row="2" Grid.Column="1" Background="#1F1F25" CornerRadius="6" Padding="10,6,10,10">
            <TabControl x:Name="SideTabs" Background="Transparent" BorderThickness="0" Padding="0">
              <TabItem Header="Detalles" x:Name="TabSideDetail">
                <ScrollViewer VerticalScrollBarVisibility="Auto">
                  <StackPanel x:Name="TweakDetail" Margin="2,8,4,4">
                    <TextBlock Style="{StaticResource Note}" Text="Pasa el ratón por un ajuste: aquí verás qué hace, qué ganas, qué cuesta, si conviene a tu equipo y qué cambia exactamente. ★ recomendado aquí · ✓ ya aplicado · – no aplica en este equipo. Todo se puede deshacer."/>
                  </StackPanel>
                </ScrollViewer>
              </TabItem>
              <TabItem Header="Preferencias" x:Name="TabSidePrefs">
                <ScrollViewer VerticalScrollBarVisibility="Auto">
                  <StackPanel>
                    <TextBlock Style="{StaticResource Note}" Margin="4,8,4,6" Text="Se aplican al marcar o desmarcar."/>
                    <StackPanel x:Name="PrefPanel"/>
                    <TextBlock Text="Plan de energía" Style="{StaticResource Head}"/>
                    <TextBlock x:Name="PlanNote" Style="{StaticResource Note}"/>
                    <WrapPanel>
                      <Button x:Name="BtnPlanAdd" Content="Añadir y activar"/>
                      <Button x:Name="BtnPlanRemove" Content="Quitar"/>
                    </WrapPanel>
                    <TextBlock Text="DNS" Style="{StaticResource Head}"/>
                    <TextBlock x:Name="DnsNote" Style="{StaticResource Note}"/>
                    <ComboBox x:Name="DnsCombo" Margin="3"/>
                    <WrapPanel>
                      <Button x:Name="BtnDns" Content="Usar este DNS"/>
                      <Button x:Name="BtnDnsUndo" Content="Volver al que tenía"/>
                    </WrapPanel>
                  </StackPanel>
                </ScrollViewer>
              </TabItem>
              <TabItem Header="Perfiles" x:Name="TabSideProfiles">
                <ScrollViewer VerticalScrollBarVisibility="Auto">
                  <StackPanel Margin="2,0,4,4">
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
          <TextBlock Grid.Row="1" Style="{StaticResource Note}" Text="Sólo aparecen las apps que están instaladas. Quitar una la desinstala para todos los usuarios; deshacer la reinstala desde Microsoft Store con winget. Una app cerrada no cuesta FPS: esto es espacio, actualizaciones en segundo plano y un menú Inicio limpio. «Necesaria aquí» marca lo que tu equipo usa."/>
          <ScrollViewer Grid.Row="2" VerticalScrollBarVisibility="Auto">
            <StackPanel x:Name="DebloatPanel" Margin="0,0,8,0"/>
          </ScrollViewer>
        </Grid>
      </TabItem>

      <TabItem Header="Instalar" x:Name="TabInstalar">
        <Grid Margin="14,10,14,10">
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
          <WrapPanel Grid.Row="0">
            <TextBlock Text="Buscar:" VerticalAlignment="Center" Margin="2,0,6,0" Foreground="#9A9AA5"/>
            <TextBox x:Name="SearchBox" Style="{StaticResource Field}" Width="220" ToolTip="Por nombre o por lo que hace (Ctrl+F)"/>
            <Button x:Name="BtnInstallSuggested" Content="Sugeridos para este equipo"/>
            <Button x:Name="BtnInstallNone" Content="Ninguno"/>
            <Button x:Name="BtnUpgradeAll" Content="Actualizar todo" Margin="16,3,3,3" ToolTip="Actualiza con winget todo lo que tenga versión nueva"/>
            <Button x:Name="BtnInstalledRefresh" Content="Ver lo instalado"/>
          </WrapPanel>
          <TextBlock x:Name="InstallNote" Grid.Row="1" Style="{StaticResource Note}" Text="Con winget, en su propia ventana para que veas el progreso. ✓ ya instalado · ★ sugerido para este equipo."/>
          <ScrollViewer Grid.Row="2" VerticalScrollBarVisibility="Auto">
            <StackPanel>
              <TextBlock x:Name="AppSearchNone" Style="{StaticResource Note}" FontSize="14" Margin="4,14,4,4" Visibility="Collapsed"/>
              <WrapPanel x:Name="AppsPanel" Margin="0,0,8,0"/>
            </StackPanel>
          </ScrollViewer>
          <DockPanel Grid.Row="3" Margin="0,8,0,0" LastChildFill="False">
            <Button x:Name="BtnInstall" Content="Instalar seleccionados" Style="{StaticResource Accent}" DockPanel.Dock="Right" FontSize="14"/>
            <Button x:Name="BtnUninstall" Content="Desinstalar seleccionados" DockPanel.Dock="Right"/>
          </DockPanel>
        </Grid>
      </TabItem>

      <TabItem Header="Arranque" x:Name="TabInicio">
        <Grid Margin="14,10,14,10">
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
          <WrapPanel Grid.Row="0">
            <Button x:Name="BtnStartupJunk" Content="Desactivar los prescindibles" Style="{StaticResource Accent}"/>
            <Button x:Name="BtnStartupRefresh" Content="Volver a leer"/>
          </WrapPanel>
          <TextBlock Grid.Row="1" Style="{StaticResource Note}" Text="Lo que arranca solo al iniciar sesión. Desmarcar no borra nada: es el mismo interruptor del Administrador de tareas, y se aplica al momento. Prescindible: funciona igual abriéndolo cuando lo necesites."/>
          <ScrollViewer Grid.Row="2" VerticalScrollBarVisibility="Auto">
            <StackPanel x:Name="StartupPanel" Margin="0,4,8,0"/>
          </ScrollViewer>
        </Grid>
      </TabItem>

      <TabItem Header="Juegos" x:Name="TabJuegos">
        <Grid>
          <Grid x:Name="GalleryPage" Margin="14,8,14,8">
            <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
            <DockPanel Grid.Row="0">
              <Button x:Name="BtnGamesRefresh" Content="Volver a buscar" DockPanel.Dock="Right" VerticalAlignment="Center"/>
              <Button x:Name="BtnGamesAdd" Content="Añadir un juego…" DockPanel.Dock="Right" VerticalAlignment="Center" ToolTip="Si un juego no aparece, elige su .exe"/>
              <Button x:Name="BtnGamesOptimize" Content="Optimizar todos" Style="{StaticResource Accent}" DockPanel.Dock="Right" VerticalAlignment="Center" FontSize="14" ToolTip="A cada juego, el frame pacer a la medida de tu monitor y, si tienes dos gráficas, la potente. Se aplica solo cada vez que abres el juego, sin inyectar nada en él."/>
              <TextBox x:Name="GameSearch" Style="{StaticResource Field}" Width="190" DockPanel.Dock="Right" Margin="3,3,10,3" ToolTip="Buscar un juego por su nombre (Ctrl+F)"/>
              <TextBlock Text="Buscar:" DockPanel.Dock="Right" VerticalAlignment="Center" Foreground="#9A9AA5" Margin="0,0,4,0"/>
              <TextBlock Text="Tus juegos" FontSize="20" FontWeight="SemiBold" Foreground="#E8E8E8" VerticalAlignment="Center"/>
            </DockPanel>
            <TextBlock x:Name="GamesNote" Grid.Row="1" Style="{StaticResource Note}" Text="Buscando los juegos de Steam, Epic, GOG, Xbox, EA, Ubisoft, Battle.net, Riot…"/>
            <StackPanel Grid.Row="2">
              <StackPanel x:Name="SafetyAlerts"/>
              <StackPanel x:Name="PacerAlerts"/>
              <WrapPanel>
                <CheckBox x:Name="ChkUpkeep" Content="Optimizar automáticamente los juegos que instale" VerticalAlignment="Center" IsEnabled="False" ToolTip="Al iniciar sesión, sin abrir Win Juicer: optimiza los juegos nuevos y recalcula el frame pacer si cambias de monitor. Copia Win Juicer a Program Files (sólo administradores pueden cambiarlo) y crea una tarea de inicio de sesión; desmárcalo para quitar las dos cosas."/>
                <Button x:Name="BtnPacerOptions" Content="Mi pantalla y el frame pacer…" Margin="16,3,3,3"/>
                <Button x:Name="BtnGamesShowHidden" Content="Mostrar ocultos" Margin="3" Visibility="Collapsed" ToolTip="Lo que marcaste como «no es un juego». Ocultar no borra nada ni toca lo que Win Juicer haya puesto"/>
              </WrapPanel>
              <Border x:Name="PacerOptions" Visibility="Collapsed" Background="#1F1F25" CornerRadius="6" Padding="12,4,12,10" Margin="0,4,0,6">
                <StackPanel>
                  <TextBlock x:Name="LimitNote" Style="{StaticResource Note}" Text="Un ritmo de fotogramas por juego, por frametime, que se aplica solo cada vez que lo abres, sin inyectar nada en el juego (los anti-trampas no tienen nada que objetar)."/>
                  <WrapPanel>
                    <TextBlock Text="Cómo usas tu monitor:" VerticalAlignment="Center" Margin="4,0,6,0" Foreground="#9A9AA5"/>
                    <ComboBox x:Name="MonitorMode" Width="430" Margin="3" ToolTip="El monitor no dice si tienes ELMB, DyAc o similar encendido: dilo aquí y el ritmo se ajusta"/>
                    <Button x:Name="BtnLimitRecalc" Content="Recalcular los ritmos"/>
                  </WrapPanel>
                  <WrapPanel>
                    <TextBlock Text="Motor:" VerticalAlignment="Center" Margin="4,0,6,0" Foreground="#9A9AA5"/>
                    <ComboBox x:Name="PacerEngine" Width="290" Margin="3" IsEnabled="False" ToolTip="Con estrobo, RivaTuner admite décimas y puede ir justo por debajo del refresco real; el driver de NVIDIA, sólo números enteros">
                      <ComboBoxItem Content="Automático (el driver si hay NVIDIA)" Tag="Auto"/>
                      <ComboBoxItem Content="Driver de NVIDIA" Tag="nvidia"/>
                      <ComboBoxItem Content="RivaTuner (admite décimas)" Tag="rtss"/>
                    </ComboBox>
                    <Button x:Name="BtnPacerForget" Content="Olvidar calibraciones" IsEnabled="False"/>
                    <Button x:Name="BtnNvRestore" Content="Restaurar perfiles de NVIDIA…" ToolTip="Pone la copia de los perfiles del driver que Win Juicer hizo antes de su primer cambio en ellos. Sustituye TODOS los ajustes de perfiles de NVIDIA por los de la copia."/>
                    <Button x:Name="BtnPacerInstallRtss" Content="Instalar RivaTuner (gratis)" Visibility="Collapsed" ToolTip="El motor del frame pacer sin gráfica NVIDIA y, con estrobo, el que admite décimas. Se instala con winget en su propia ventana."/>
                  </WrapPanel>
                  <StackPanel x:Name="PacerPanel"/>
                  <StackPanel x:Name="AdvancedGames">
                    <TextBlock Text="Medir cualquier juego" Style="{StaticResource Head}"/>
                    <TextBlock Style="{StaticResource Note}" Text="Mide el juego que tengas delante mientras dura la medida, aunque no esté en la galería."/>
                    <WrapPanel>
                      <ComboBox x:Name="FrameSeconds" Width="130" Margin="3" SelectedIndex="1">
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
            <ScrollViewer x:Name="GalleryScroll" Grid.Row="3" VerticalScrollBarVisibility="Auto">
              <StackPanel>
                <TextBlock x:Name="GameSearchNone" Style="{StaticResource Note}" FontSize="14" Margin="4,14,4,4" Visibility="Collapsed"/>
                <StackPanel x:Name="GalleryPanel" Margin="0,2,8,8"/>
              </StackPanel>
            </ScrollViewer>
          </Grid>

          <Grid x:Name="GamePage" Visibility="Collapsed" Margin="14,8,14,8">
            <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
            <Button x:Name="BtnGameBack" Grid.Row="0" Content="← Todos los juegos" HorizontalAlignment="Left"/>
            <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto">
              <Grid Margin="0,10,8,10">
                <Grid.ColumnDefinitions><ColumnDefinition Width="250"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <StackPanel Grid.Column="0">
                  <Border x:Name="GameCover" Width="230" Height="345" CornerRadius="8" Background="#1F1F25" HorizontalAlignment="Left" ClipToBounds="True"/>
                  <TextBlock x:Name="GameExe" Style="{StaticResource Note}" Margin="2,8,12,2" TextTrimming="CharacterEllipsis"/>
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
                  <CheckBox x:Name="GamePacerOn" Content="Activado en este juego" FontSize="14"/>
                  <Button x:Name="BtnGameInstallRtss" Content="Instalar RivaTuner (gratis)" HorizontalAlignment="Left" Visibility="Collapsed"/>
                  <StackPanel x:Name="GamePacerBox" Margin="22,2,0,0">
                    <CheckBox x:Name="GamePrudent" Content="Modo prudente: sólo el límite de FPS" Margin="2,6,2,0" ToolTip="Para un juego que se congela o se cierra: el frame pacer marca sólo el ritmo y deja la sincronización vertical y la cola de fotogramas como las ponga el juego. Win Juicer lo activa solo si un juego falla después de optimizarlo."/>
                    <TextBlock Text="¿Qué prefieres?" Foreground="#9A9AA5" Margin="2,8,2,2"/>
                    <RadioButton x:Name="GameFluidez" GroupName="GamePriority" VerticalContentAlignment="Top">
                      <StackPanel>
                        <TextBlock Text="Fluidez" FontWeight="SemiBold"/>
                        <TextBlock Text="El ritmo más estable posible, sin tirones. Lo mejor para la mayoría de juegos." Foreground="#9A9AA5" TextWrapping="Wrap"/>
                      </StackPanel>
                    </RadioButton>
                    <RadioButton x:Name="GameLatencia" GroupName="GamePriority" VerticalContentAlignment="Top">
                      <StackPanel>
                        <TextBlock Text="Latencia mínima" FontWeight="SemiBold"/>
                        <TextBlock x:Name="GameLatenciaNote" Text="Para juegos competitivos. Al calibrar, si tu PC da para el doble de tus Hz o más, sube ahí: cada fotograma llega antes a la pantalla." Foreground="#9A9AA5" TextWrapping="Wrap"/>
                      </StackPanel>
                    </RadioButton>
                    <TextBlock Text="Ritmo" Foreground="#9A9AA5" Margin="2,10,2,2"/>
                    <RadioButton x:Name="GameRateAuto" GroupName="GameRate">
                      <TextBlock x:Name="GameRateAutoText" Text="Automático, para tu pantalla"/>
                    </RadioButton>
                    <Button x:Name="BtnGameWhy" Content="¿Por qué este número?" HorizontalAlignment="Left" Margin="22,0,0,0" ToolTip="Cómo se ha calculado el ritmo automático de este juego"/>
                    <TextBlock x:Name="GameWhyText" Style="{StaticResource Note}" Visibility="Collapsed" Margin="22,0,4,6"/>
                    <StackPanel Orientation="Horizontal">
                      <RadioButton x:Name="GameRateManual" GroupName="GameRate" Content="Elegido por mí:"/>
                      <TextBox x:Name="GameFps" Style="{StaticResource Field}" Width="64"/>
                      <TextBlock Text="FPS" VerticalAlignment="Center" Foreground="#9A9AA5" Margin="2,0,6,0"/>
                      <Button x:Name="BtnGameFpsSet" Content="Usar"/>
                    </StackPanel>
                    <WrapPanel Margin="0,8,0,0">
                      <Button x:Name="BtnGameCalibrate" Content="Calibrar (empieza en 10 s)" ToolTip="Mide el juego con su ritmo y te propone el que sostiene de verdad: bajarlo si no llega o si la gráfica va al límite, subirlo si sobra margen. No cambia nada hasta que aceptes"/>
                      <ComboBox x:Name="GameCalSeconds" Width="120" Margin="3" SelectedIndex="0" ToolTip="Cuánto dura la medida: más tiempo, más fiable">
                        <ComboBoxItem Content="60 segundos" Tag="60"/>
                        <ComboBoxItem Content="90 segundos" Tag="90"/>
                        <ComboBoxItem Content="120 segundos" Tag="120"/>
                      </ComboBox>
                      <Button x:Name="BtnGameVerify" Content="Verificar (45 s)" Visibility="Collapsed" ToolTip="Mide el juego 45 s con el ritmo ya aplicado y comprueba que lo sostiene. Si no llega, te propone bajarlo otro poco; si era una subida y no se confirma, se vuelve al ritmo de antes"/>
                    </WrapPanel>
                    <TextBlock Style="{StaticResource Note}" Text="Calibrar: elige tu escena más exigente y habitual (no un menú), sin Alt-Tab, durante toda la medida. Abre el juego, pulsa y vuelve a él antes de 10 segundos; juega con normalidad y Win Juicer te propone un ritmo. Hasta que aceptes, no se cambia nada."/>
                    <TextBlock x:Name="GameCalibAge" Style="{StaticResource Note}" Visibility="Collapsed"/>
                  </StackPanel>

                  <TextBlock Text="Más rendimiento" Style="{StaticResource Head}" FontSize="16"/>
                  <CheckBox x:Name="GameGpuOn" Content="Usar siempre la gráfica potente" ToolTipService.ShowOnDisabled="True"/>
                  <CheckBox x:Name="GamePrioOn" Content="Darle prioridad por encima de lo normal en el procesador" ToolTip="Ayuda si otros programas compiten por el procesador mientras juegas. No «alta»: con alta el equipo puede congelarse"/>

                  <TextBlock Text="Medir" Style="{StaticResource Head}" FontSize="16"/>
                  <TextBlock Style="{StaticResource Note}" Text="Elige tu escena más exigente y habitual (no un menú), sin Alt-Tab, durante toda la medida. Abre el juego, pulsa y vuelve a él: mide la duración que elijas junto a «Calibrar» y te dice FPS, tirones, latencia y qué limita. Cada medida se compara con la anterior."/>
                  <Button x:Name="BtnGameMeasure" Content="Medir este juego (empieza en 10 s)" HorizontalAlignment="Left"/>
                  <StackPanel x:Name="GameMeasurePanel"/>

                  <TextBlock Text="Dentro del juego" Style="{StaticResource Head}" FontSize="16"/>
                  <TextBlock Style="{StaticResource Note}" Text="Lo que Win Juicer no puede cambiar desde fuera: qué poner en las opciones del juego, para tu gráfica y tu monitor."/>
                  <StackPanel x:Name="GameTipsPanel"/>
                </StackPanel>
              </Grid>
            </ScrollViewer>
          </Grid>
        </Grid>
      </TabItem>

      <TabItem Header="Ajuste fino" x:Name="TabAjusteFino">
        <ScrollViewer VerticalScrollBarVisibility="Auto">
          <StackPanel Margin="14,4,14,10">
            <TextBlock Text="Undervolt y overclock para tu equipo" Style="{StaticResource Head}"/>
            <TextBlock Style="{StaticResource Note}" Text="El del procesador va en la BIOS: la placa lo guarda y lo aplica en cada arranque sin ningún programa, y Win Juicer no instala drivers de núcleo para tocarlo desde Windows (Defender los marca como vulnerables y los anti-trampas los vigilan). El de la gráfica, en su herramienta (Afterburner, AMD Software o Intel), que lo aplica al iniciar. Aquí tienes los valores de partida para tus componentes."/>
            <StackPanel x:Name="FineGuidePanel"/>
            <TextBlock Text="Lo que has aplicado" Style="{StaticResource Head}"/>
            <TextBlock Style="{StaticResource Note}" Text="Apúntalo y Win Juicer lo recordará: en cada inicio de sesión comprueba que una actualización de BIOS no lo ha borrado, que la RAM sigue a su velocidad y que no hay errores ni cuelgues desde entonces, y te avisa si algo cambia."/>
            <Grid Margin="0,4,0,0">
              <Grid.ColumnDefinitions><ColumnDefinition Width="160"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
              <TextBlock Grid.Row="0" Text="Procesador (BIOS)" VerticalAlignment="Center" Foreground="#9A9AA5"/>
              <TextBox Grid.Row="0" Grid.Column="1" x:Name="FineCpu" Margin="3" ToolTip="Por ejemplo: Curve Optimizer -30, o offset -40 mV"/>
              <TextBlock Grid.Row="1" Text="Gráfica" VerticalAlignment="Center" Foreground="#9A9AA5"/>
              <TextBox Grid.Row="1" Grid.Column="1" x:Name="FineGpu" Margin="3" ToolTip="Por ejemplo: curva 900 mV a 1900 MHz, memoria +500"/>
              <TextBlock Grid.Row="2" Text="La aplica" VerticalAlignment="Center" Foreground="#9A9AA5"/>
              <ComboBox Grid.Row="2" Grid.Column="1" x:Name="FineGpuTool" Margin="3" Width="220" HorizontalAlignment="Left" SelectedIndex="0">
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

      <TabItem Header="Mantenimiento" x:Name="TabMantenimiento">
        <ScrollViewer VerticalScrollBarVisibility="Auto">
          <StackPanel Margin="14,4,14,10">
            <TextBlock Text="Limpieza y reparación" Style="{StaticResource Head}"/>
            <TextBlock Style="{StaticResource Note}" Text="Cada tarea se abre en su propia ventana. No se pueden deshacer, por eso sólo borran lo que Windows regenera. La caché de shaders y Prefetch no se tocan: vaciarlas hace que la próxima partida tenga tirones."/>
            <WrapPanel>
              <Button x:Name="BtnCleanup" Content="Limpiar temporales"/>
              <Button x:Name="BtnOptimize" Content="Optimizar unidades (TRIM)"/>
              <Button x:Name="BtnComponents" Content="Limpiar componentes (WinSxS)"/>
              <Button x:Name="BtnRepair" Content="Reparar Windows (DISM + SFC)"/>
              <Button x:Name="BtnNetReset" Content="Restablecer la red"/>
              <Button x:Name="BtnWuReset" Content="Restablecer Windows Update"/>
              <Button x:Name="BtnRestorePoint" Content="Crear punto de restauración"/>
              <Button x:Name="BtnOpenLog" Content="Abrir el registro de Win Juicer" ToolTip="El archivo registro.log: lo que Win Juicer ha hecho y lo que ha fallado, con su fecha. Se abre con el Bloc de notas."/>
            </WrapPanel>
            <TextBlock Text="Componentes de Windows" Style="{StaticResource Head}"/>
            <TextBlock Style="{StaticResource Note}" Text="Se activan o desactivan al marcar; algunos piden reiniciar."/>
            <StackPanel x:Name="CompPanel"/>
          </StackPanel>
        </ScrollViewer>
      </TabItem>

      <TabItem Header="Deshacer" x:Name="TabDeshacer">
        <Grid Margin="14,10,14,10">
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
          <WrapPanel Grid.Row="0">
            <Button x:Name="BtnUndoChecked" Content="Deshacer seleccionados" Style="{StaticResource Accent}"/>
            <Button x:Name="BtnUndoAll" Content="Deshacer todo"/>
          </WrapPanel>
          <TextBlock x:Name="UndoNote" Grid.Row="1" Style="{StaticResource Note}"/>
          <ScrollViewer Grid.Row="2" VerticalScrollBarVisibility="Auto">
            <StackPanel x:Name="UndoPanel" Margin="0,0,8,0"/>
          </ScrollViewer>
        </Grid>
      </TabItem>

      <TabItem Header="No hacemos" x:Name="TabMitos">
        <ScrollViewer VerticalScrollBarVisibility="Auto">
          <StackPanel x:Name="MythsPanel" Margin="14,4,14,10"/>
        </ScrollViewer>
      </TabItem>
    </TabControl>

    <Border Grid.Row="2" Background="#141417" Padding="16,6">
      <DockPanel>
        <ProgressBar x:Name="Busy" Width="140" Height="4" IsIndeterminate="True" Visibility="Collapsed" DockPanel.Dock="Right" Margin="12,0,0,0" Foreground="#F5B400" Background="#33333C" BorderThickness="0"/>
        <!-- Not Btn…: those go off while something runs, and this one is for then. As tall as the line of text. -->
        <Button x:Name="CancelTask" Content="Cancelar" DockPanel.Dock="Right" Visibility="Collapsed" Padding="10,1" FontSize="12" Margin="12,-2,0,-2" ToolTip="Para lo que está en marcha. Sólo aparece cuando pararlo no deja nada a medias."/>
        <TextBlock x:Name="RebootNote" Foreground="#F5B400" DockPanel.Dock="Right" Margin="12,0,0,0" TextTrimming="CharacterEllipsis" MaxWidth="520"/>
        <TextBlock x:Name="Status" Foreground="#9A9AA5" TextTrimming="CharacterEllipsis" Text="Listo."/>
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

# Silent: the tests drive the window with nobody to click, so messages are
# collected and every question is answered «No».
# NoOwner: there is no window to put it over (it did not open, or it has closed).
function Show-JuicerGuiMessage {
    param([string]$Text, [string]$Kind = 'Information', [string]$Buttons = 'OK', [switch]$NoOwner)
    if ($script:Gui -and $null -ne $script:Gui.Silent) { [void]$script:Gui.Silent.Add("[$Kind] $Text"); return 'No' }
    $mb = 'System.Windows.MessageBox' -as [type]
    if ($NoOwner) { return [string]$mb::Show($Text, 'Win Juicer', $Buttons, $Kind) }
    [string]$mb::Show($script:Gui.Window, $Text, 'Win Juicer', $Buttons, $Kind)
}

function Confirm-JuicerGui {
    param([string]$Text, [string]$Kind = 'Question')
    (Show-JuicerGuiMessage $Text $Kind 'YesNo') -eq 'Yes'
}

# The buttons that only move around, tick boxes or show something that is already there: never off
# because something is running. None of them may start a task (tests/Ventana.Tests.ps1 looks).
$script:GuiAlwaysOn = @(
    'BtnGameBack', 'BtnGameIntroClose', 'BtnGameWhy', 'BtnPacerOptions', 'BtnGamesShowHidden', 'BtnHomeGames', 'BtnHomeAudit'
    'BtnUpdateCopy', 'BtnAuditSave', 'BtnOpenLog', 'BtnDebloatRecommended', 'BtnDebloatNone', 'BtnDebloatReinstall', 'BtnInstallSuggested', 'BtnInstallNone'
    'BtnSelRecomendado', 'BtnSelSeguro', 'BtnSelRendimiento', 'BtnSelExtremo', 'BtnSelNinguno', 'BtnSelSave', 'BtnSelLoad'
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
    $script:Gui.C.Status.Text = $Text
    $script:Gui.C.Status.ToolTip = $(if ($Text) { $Text } else { $null })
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

# The bar that moves, whenever something is running, and «Cancelar» only when stopping it leaves
# nothing halfway.
function Show-JuicerGuiProgress {
    $t = $script:Gui.Task
    $script:Gui.C.Busy.Visibility = $(if ($t) { 'Visible' } else { 'Collapsed' })
    $can = $t -and -not $t.Cancelled -and $script:CancellableWork -contains $t.Work -and -not $script:Gui.Sync.Mutating
    $script:Gui.C.CancelTask.Visibility = $(if ($can) { 'Visible' } else { 'Collapsed' })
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
        try { $out.User = Get-JuicerUserMismatch } catch { Write-JuicerLog "No se pudo comparar usuarios: $_" }
        $Sync.Status = 'Poniendo al día lo de tus juegos…'
        $games = @()
        Enter-JuicerGuiChange $Sync
        try { $games = @(Invoke-JuicerPacerPending) + @(Repair-JuicerGameSetups) } catch { Write-JuicerLog "No se pudo poner al día lo de los juegos: $_" } finally { $Sync.Mutating = $false }
        $out.GameFixes = @($games | ForEach-Object { @{ Title = $_.Title; Outcome = $_.Outcome } })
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
        @{ Findings = $f }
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
        foreach ($t in $tweaks) {
            $i++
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
        foreach ($id in $undo) {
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
    TasksOff   = {
        $Sync.Status = 'Quitando las tareas…'
        @{ Stuck = @(Disable-JuicerActiveTasks @($A.Tasks)); Upkeep = [bool](Test-JuicerUpkeep) }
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
            Page = (Get-JuicerGuiGamePage $g); Pending = (Get-JuicerGuiPending)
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
        if ($t.Off) {
            $inverse = Get-JuicerInverseTweak $t
            $is = Get-JuicerTweakState $inverse $journal
            $full[$inverse.Id] = $is
            $inv = $is.State
        }
        $states[$t.Id] = @{ State = $s.State; Reason = $s.Reason; Undoable = $s.Undoable; Inverse = $inv }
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
# its way (Extras, Games, GameCalibrate, searching for the games again): that says so itself, step by
# step, with Sync.Mutating.
$script:GuiWorkWrites = @{
    Init = $false; Extras = $false; Update = $false; Ready = $false; Audit = $false; Measure = $false; Debloat = $false; Installed = $false
    Snapshot = $false; Games = $false; GamePage = $false; Covers = $false; ShieldCheck = $false; ActiveTasks = $false
    CleanupPreview = $false; OptimizeWarning = $false; NetWarning = $false
    Frames = $false; GameMeasure = $false; GameCalibrate = $false
    CopyUpdate = $true; Run = $true; TasksOff = $true; Restore = $true; Explorer = $true
    GameAction = $true; GameSetup = $true; GameCalApply = $true; GameVerify = $true; PacerPending = $true
    Limiter = $true; Upkeep = $true; MonitorMode = $true; Shield = $true; NvRestore = $true
    Startup = @('Item', 'Disable'); FineTune = @('Save', 'Forget')
}

# What can be stopped halfway: only what reads. Never what applies, undoes, restores or installs, nor
# anything of the content protection.
$script:CancellableWork = 'Frames', 'GameMeasure', 'GameCalibrate', 'Installed', 'Audit', 'CleanupPreview'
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
            if ($d.Action -eq 'Ask' -and -not (Confirm-JuicerGui $d.Text 'Warning')) { break }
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

function Get-JuicerStateSuffix {
    param([string]$State)
    switch ($State) {
        'Aplicado' { return @('  ✓', '#4CC38A') }
        'Parcial' { return @('  ~ a medias', '#F5B400') }
        'NoAplica' { return @('  – no aplica', '#6E6E78') }
        'Error' { return @('  ! sin leer', '#E5484D') }
    }
    @('', '#9A9AA5')
}

$script:GuiLevelColors = @{ 0 = '#9A9AA5'; 1 = '#4CC38A'; 2 = '#4EA1FF'; 3 = '#E5484D' }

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
    if ($a -and $a.Verdict -eq 'Recomendado') { & $add '★ ' '#F5B400' 0 }
    & $add $Tweak.Title $(if ($Tweak.Level -eq 3) { '#FF8A80' } else { '#E8E8E8' }) 0
    & $add ('  ' + $script:LevelNames[[int]$Tweak.Level].ToLowerInvariant()) $script:GuiLevelColors[[int]$Tweak.Level] 11
    if ($Tweak.Reboot -in 'Reinicio', 'Sesion') { & $add $(if ($Tweak.Reboot -eq 'Reinicio') { '  ↻ reinicio' } else { '  ↻ sesión' }) '#6E6E78' 11 }
    $suffix = Get-JuicerStateSuffix $state
    if ($suffix[0]) { & $add $suffix[0] $suffix[1] 0 }
    $cb = New-JuicerUi CheckBox @{ Content = $row; Tag = $Tweak.Id; VerticalContentAlignment = 'Top' }
    if ($state -eq 'NoAplica' -or ($state -eq 'Aplicado' -and -not $s.Undoable)) { $cb.Opacity = 0.6 }
    if ($state -eq 'NoAplica') { $cb.IsEnabled = $false }
    $cb.Add_MouseEnter({ Show-JuicerGuiTweakDetail ([string]$this.Tag) })
    $cb.Add_Click({ Show-JuicerGuiTweakDetail ([string]$this.Tag) -Focus; Update-JuicerGuiTweakCount })
    $script:Gui.Checks[$Tweak.Id] = $cb
    $cb
}

# A category's title with «todos» and «ninguno» for the ones shown in it.
function New-JuicerGuiCategoryHead {
    param([string]$Name)
    $dock = New-JuicerUi DockPanel @{ Margin = '2,12,2,4' }
    foreach ($label in 'ninguno', 'todos') {
        $b = New-JuicerUi Button @{ Content = $label; Tag = @{ Category = $Name; On = ($label -eq 'todos') }; Padding = '7,1'; Margin = '3,0,0,0'; FontSize = 11; ToolTip = $(if ($label -eq 'todos') { 'Marca los que se ven de esta categoría y se pueden aplicar' } else { 'Desmarca los de esta categoría' }) }
        ('System.Windows.Controls.DockPanel' -as [type])::SetDock($b, 'Right')
        $b.Add_Click({ Set-JuicerGuiCategoryChecks $this.Tag.Category ([bool]$this.Tag.On) })
        [void]$dock.Children.Add($b)
    }
    [void]$dock.Children.Add((New-JuicerUi TextBlock @{ Text = $Name; Foreground = '#F5B400'; FontWeight = 'SemiBold'; FontSize = 14; VerticalAlignment = 'Center' }))
    $dock
}

function Show-JuicerGuiTweaks {
    $c = $script:Gui.C
    $checked = @($script:Gui.Checks.Keys | Where-Object { $script:Gui.Checks[$_].IsChecked })
    $script:Gui.Checks = @{}
    $script:Gui.TweakGroups = New-Object System.Collections.ArrayList
    $script:Gui.DetailId = $null
    $c.TweakList.Children.Clear()
    $catalog = @(Get-JuicerCatalog)
    # One column, in the catalog's order: one line per tweak, read top to bottom.
    foreach ($cat in $script:CategoryOrder) {
        if ($cat -in 'Preferencias', 'Componentes', 'Apps') { continue }
        $items = @($catalog | Where-Object { $_.Category -eq $cat })
        if ($items.Count -eq 0) { continue }
        $head = New-JuicerGuiCategoryHead $cat
        [void]$c.TweakList.Children.Add($head)
        $boxes = @()
        foreach ($t in $items) {
            $cb = New-JuicerTweakCheck $t
            $s = $script:Gui.Snapshot.States[$t.Id]
            if ($checked -contains $t.Id -and $cb.IsEnabled -and $s -and $s.State -in 'Pendiente', 'Parcial') { $cb.IsChecked = $true }
            [void]$c.TweakList.Children.Add($cb)
            $boxes += @{ Check = $cb; Tweak = $t }
        }
        [void]$script:Gui.TweakGroups.Add(@{ Name = $cat; Head = $head; Items = $boxes })
    }
    Show-JuicerGuiToggles 'Preferencias' $c.PrefPanel
    Show-JuicerGuiToggles 'Componentes' $c.CompPanel
    Show-JuicerGuiPowerAndDns
    Set-JuicerGuiTweakFilter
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
    foreach ($g in @($script:Gui.TweakGroups)) {
        $any = $false
        foreach ($e in $g.Items) {
            $s = $script:Gui.Snapshot.States[$e.Tweak.Id]
            $a = $script:Gui.Advice[$e.Tweak.Id]
            $ok = Test-JuicerTweakFilter $e.Tweak $q $level $show $(if ($s) { $s.State } else { 'Pendiente' }) $(if ($a) { $a.Verdict } else { '' }) ([bool]$e.Check.IsChecked)
            $e.Check.Visibility = $(if ($ok) { 'Visible' } else { 'Collapsed' })
            if ($ok) { $any = $true }
        }
        $g.Head.Visibility = $(if ($any) { 'Visible' } else { 'Collapsed' })
    }
    Update-JuicerGuiTweakCount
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

# Everything about one tweak, for someone deciding whether they want it.
# Hovering only fills it in; Focus (a click) also brings its tab to the front,
# so moving the mouse never takes the preferences away from under it.
function Show-JuicerGuiTweakDetail {
    param([string]$Id, [switch]$Focus)
    if ($Focus) { $script:Gui.C.SideTabs.SelectedItem = $script:Gui.C.TabSideDetail }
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
        $vc = @{ Recomendado = '#4CC38A'; Opcional = '#F5B400'; NoRecomendado = '#E5484D' }[$a.Verdict]
        & $add "Para este equipo: $verdict. $($a.Reason)" $vc 'Normal' 12 '0,4,0,0'
    }
    foreach ($sec in @(@('Qué hace', $t.What), @('Qué ganas', $t.Gain), @('Qué cuesta', $t.Cost))) {
        & $add $sec[0] '#F5B400' 'SemiBold' 13 '0,10,0,0'
        & $add $sec[1]
    }
    & $add 'Qué cambia exactamente' '#F5B400' 'SemiBold' 13 '0,10,0,0'
    $lines = @($script:Gui.Snapshot.Changes[$Id])
    if ($lines.Count -eq 0) { $lines = @($(if ($script:Gui.ChangesPending) { '(calculando…)' } else { '(nada en este equipo)' })) }
    $box = New-JuicerUi TextBlock @{ Text = (($lines | ForEach-Object { '· ' + $_ }) -join "`n"); FontFamily = 'Consolas'; FontSize = 11; Foreground = '#C8C8D0'; TextWrapping = 'Wrap'; Margin = '0,2,0,0' }
    [void]$p.Children.Add($box)
    & $add "Se deshace en Deshacer, o desde la línea de órdenes con -Deshacer $Id. Para aplicarlo así: -Aplicar $Id." '#6E6E78' 'Normal' 11 '0,10,0,0'
}

# Preferences and components: checked means on, and a click applies.
function Show-JuicerGuiToggles {
    param([string]$Category, $Panel)
    $Panel.Children.Clear()
    $waiting = Get-JuicerGuiQueuedToggles $script:Gui.Queue
    foreach ($t in @(Get-JuicerCatalog | Where-Object { $_.Category -eq $Category })) {
        $s = $script:Gui.Snapshot.States[$t.Id]
        $cb = New-JuicerUi CheckBox @{ Content = $t.Title; Tag = $t.Id; ToolTip = (Get-JuicerGuiTweakTip $t) }
        $cb.IsChecked = $(if ($waiting.ContainsKey($t.Id)) { $waiting[$t.Id] } else { [bool]($s -and $s.State -eq 'Aplicado') })
        if (-not $s -or $s.State -in 'NoAplica', 'Error') { $cb.IsEnabled = $false; $cb.Opacity = 0.6 }
        $cb.Add_Click({ Invoke-JuicerGuiToggle ([string]$this.Tag) ([bool]$this.IsChecked) })
        [void]$Panel.Children.Add($cb)
    }
}

# A click on one of them: a task of its own, or one more in the one that is waiting.
function Invoke-JuicerGuiToggle {
    param([string]$Id, [bool]$On)
    if (Add-JuicerGuiToggle $script:Gui.Queue $Id $On) {
        Set-JuicerGuiStatus 'Aplicando… (espera a que acabe lo que está en marcha)'
        return
    }
    Start-JuicerGuiTask 'Aplicando…' 'Run' @{ Toggles = @(@{ Id = $Id; On = $On }) } { param($r) Complete-JuicerGuiRun $r } -Key 'preferencias'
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
        $c.ShieldNote.Text = 'Bloquea el porno en todo el equipo, en cualquier navegador, app o juego, y cierra los atajos para saltárselo, sin que nada vaya más lento. La estricta, la recomendada si es para dejarlo, también cierra proxies, VPN y Reddit y quita las ventanas privadas. Opcional, y para siempre: una vez activada no se puede desactivar.'
        return
    }
    $since = ''
    try { $since = ' desde el ' + ([datetime]$Info.Since).ToString('d') } catch { Write-Verbose "Fecha ilegible: $($Info.Since)" }
    $strict = [int]$Info.Level -ge 2
    $c.ShieldTitle.Text = "✓ Protección contra contenido adulto: activa, $(([string]$Info.LevelTitle).ToLowerInvariant())"
    $what = if ($strict) { 'Bloquea las webs para adultos, proxies y VPN en todo el equipo, el DNS sólo va al filtro, la búsqueda segura y YouTube estricto son obligatorios, y los navegadores no tienen ventanas privadas.' } else { 'Bloquea las webs para adultos en todo el equipo, cierra los atajos más comunes y obliga a la búsqueda segura. La estricta, además, cierra proxies, VPN y Reddit y quita las ventanas privadas.' }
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
    if ($fw.Count -ge 3) { $lines += "✓ Cortafuegos: $($fw.Count) reglas (el DNS no puede salir del filtro, ni cifrado)" }
    if ($browser.Count -gt 3) { $lines += "✓ Navegadores: $($browser.Count) reglas en Chrome, Edge, Brave y Firefox (búsqueda segura, YouTube restringido, sin DNS cifrado propio$(if ([int]$R.Info.Level -ge 2) { ', sin ventanas privadas ni proxy' }))" }
    elseif ($browser.Count -gt 0) { $lines += @($browser | ForEach-Object { "✓ $_" }) }
    $text = if ($lines.Count -gt 0) { "${Done}:`n`n" + ($lines -join "`n") + "`n`nCierra del todo los navegadores abiertos (Brave, Chrome y Edge siguen en segundo plano al cerrar la ventana: icono junto al reloj, «Salir»), o reinicia el PC. Después pulsa «Comprobar que funciona»." } else { $Done + '.' }
    Show-JuicerGuiMessage $text | Out-Null
    Set-JuicerGuiStatus "$Done."
}

# The check, as a message: each point with ✓, ✗ or ?, and why.
function Invoke-JuicerGuiShieldCheck {
    Start-JuicerGuiTask 'Comprobando que la protección funciona…' 'ShieldCheck' @{} -First -Quiet {
        param($r)
        $lines = foreach ($x in @($r.Checks)) {
            $m = if ($x.Ok -eq $true) { '✓' } elseif ($x.Ok -eq $false) { '✗' } else { '?' }
            "$m $($x.Title)$(if ($x.Detail) { "`n    $($x.Detail)" })"
        }
        $bad = @($r.Checks | Where-Object { $_.Ok -eq $false }).Count
        $end = if ($bad -eq 0) { 'Funciona. Si aun así una web carga, cierra el navegador del todo y vuelve a abrirlo.' } else { 'Corrige lo marcado con ✗ y vuelve a comprobarlo.' }
        Show-JuicerGuiMessage ((@($lines) -join "`n`n") + "`n`n" + $end) $(if ($bad -gt 0) { 'Warning' } else { 'Information' }) | Out-Null
        Set-JuicerGuiStatus $(if ($bad -eq 0) { 'La protección funciona.' } else { "La protección tiene $bad problema(s)." })
    }
}

# Two questions, the second a warning: there is no way back from Win Juicer.
function Invoke-JuicerGuiShieldOn {
    param([int]$Level = 2)
    if ($script:Gui.Shield -and $script:Gui.Shield.Active) { return }
    $text = (@('Protección contra contenido adulto') + @(Get-JuicerShieldExplanation $Level) + @('¿Activarla?')) -join "`n`n"
    if (-not (Confirm-JuicerGui $text)) { return }
    $name = $script:ShieldLevels[$Level].Title.ToLowerInvariant()
    if (-not (Confirm-JuicerGui "Última confirmación: después no se puede desactivar desde Win Juicer, ni con «Deshacer todo», ni bajar de nivel. ¿Activar la protección contra contenido adulto, $name, para siempre en este equipo?" 'Warning')) { return }
    Start-JuicerGuiTask 'Activando la protección contra contenido adulto…' 'Shield' @{ Level = $Level } {
        param($r)
        Complete-JuicerGuiShieldTask $r 'Protección activada'
    }
}

function Invoke-JuicerGuiShieldUp {
    if (-not ($script:Gui.Shield -and $script:Gui.Shield.Active) -or [int]$script:Gui.Shield.Level -ge 2) { return }
    $text = (@('Pasar a la estricta') + @(Get-JuicerShieldExplanation 2) + @('¿Pasar a la estricta?')) -join "`n`n"
    if (-not (Confirm-JuicerGui $text)) { return }
    if (-not (Confirm-JuicerGui 'Última confirmación: después no se puede volver a la equilibrada. ¿Pasar a la estricta para siempre?' 'Warning')) { return }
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
    if (-not (Confirm-JuicerGui "¿Bloquear $what en todo el equipo, para siempre? No se podrá desbloquear desde Win Juicer." 'Warning')) { return }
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
        $label = New-JuicerUi TextBlock @{ Text = ('{0:N2} ms' -f $target); Foreground = '#4CC38A'; FontSize = 10 }
        ('System.Windows.Controls.Canvas' -as [type])::SetLeft($label, 4)
        ('System.Windows.Controls.Canvas' -as [type])::SetTop($label, [Math]::Max(0, $y - 14))
        [void]$canvas.Children.Add($label)
    }
    $topLabel = New-JuicerUi TextBlock @{ Text = ('{0:N1} ms' -f $top); Foreground = '#6E6E78'; FontSize = 10 }
    ('System.Windows.Controls.Canvas' -as [type])::SetRight($topLabel, 4)
    [void]$canvas.Children.Add($topLabel)
    $canvas
}

function New-JuicerFindingCard {
    param([hashtable]$Finding)
    $colors = @{ Alto = '#E5484D'; Medio = '#F5B400'; Bajo = '#4EA1FF'; Info = '#6E6E78'; Ok = '#4CC38A' }
    $labels = @{ Alto = 'ALTO'; Medio = 'MEDIO'; Bajo = 'BAJO'; Info = 'INFO'; Ok = 'OK' }
    $border = New-JuicerUi Border @{ Background = '#1F1F25'; CornerRadius = '5'; Padding = '10,7'; Margin = '0,3' }
    $grid = New-JuicerUi Grid
    $c0 = New-Object System.Windows.Controls.ColumnDefinition
    $c0.Width = '64'
    $c1 = New-Object System.Windows.Controls.ColumnDefinition
    $c2 = New-Object System.Windows.Controls.ColumnDefinition
    $c2.Width = 'Auto'
    [void]$grid.ColumnDefinitions.Add($c0); [void]$grid.ColumnDefinitions.Add($c1); [void]$grid.ColumnDefinitions.Add($c2)
    $tag = New-JuicerUi TextBlock @{ Text = $labels[$Finding.Severity]; Foreground = $colors[$Finding.Severity]; FontWeight = 'Bold'; FontSize = 11; Margin = '0,2,0,0' }
    [void]$grid.Children.Add($tag)
    $text = New-JuicerUi StackPanel
    Set-JuicerGridColumn $text 1
    [void]$text.Children.Add((New-JuicerUi TextBlock @{ Text = $Finding.Title; TextWrapping = 'Wrap'; FontWeight = $(if ($Finding.Severity -in 'Alto', 'Medio') { 'SemiBold' } else { 'Normal' }) }))
    if ($Finding.Detail) { [void]$text.Children.Add((New-JuicerUi TextBlock @{ Text = $Finding.Detail; TextWrapping = 'Wrap'; Foreground = '#9A9AA5'; Margin = '0,2,0,0' })) }
    if ($Finding.Chart) { [void]$text.Children.Add((New-JuicerFrameChart $Finding.Chart)) }
    [void]$grid.Children.Add($text)
    $fix = $Finding.Fix
    $s = if ($fix -and $script:Gui.Snapshot) { $script:Gui.Snapshot.States[$fix] } else { $null }
    if ($s -and $s.State -in 'Pendiente', 'Parcial') {
        $btn = New-JuicerUi Button @{ Content = 'Aplicar'; Tag = $fix; Margin = '8,0,0,0'; VerticalAlignment = 'Top' }
        Set-JuicerGridColumn $btn 2
        $btn.Add_Click({ Invoke-JuicerGuiApply @([string]$this.Tag) })
        [void]$grid.Children.Add($btn)
    }
    $border.Child = $grid
    $border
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
    foreach ($r in @($Results | Where-Object { $_ -and $_.Reboot -eq 'Reinicio' -and $_.Outcome -in 'Aplicado', 'NoSeMantuvo' })) { $script:Gui.RebootIds[[string]$r.Id] = $true }
    $undone = @($Results | Where-Object { $_ -and $_.Outcome -eq 'Deshecho' })
    foreach ($r in $undone) { $script:Gui.RebootIds.Remove([string]$r.Id) }
    if (@($script:Gui.Findings).Count -eq 0) { return }
    $script:Gui.Findings = @(Update-JuicerFindingsForState $script:Gui.Findings $script:Gui.Snapshot.States @($script:Gui.RebootIds.Keys))
    Show-JuicerGuiAudit $script:Gui.Findings
    if ($undone.Count -gt 0 -and -not $script:Gui.AuditRunning) { Start-JuicerGuiAudit -Quiet }
}

function Show-JuicerGuiAudit {
    param([object[]]$Findings)
    $p = $script:Gui.C.AuditPanel
    $p.Children.Clear()
    [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = 'Este equipo'; Foreground = '#F5B400'; FontWeight = 'SemiBold'; FontSize = 14; Margin = '2,4,2,4' }))
    foreach ($l in (Format-JuicerHardwareSummary $script:Gui.Hw)) { [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = $l; TextWrapping = 'Wrap'; Margin = '2,1' })) }
    if (@($script:Gui.Measure).Count -gt 0) {
        [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = 'Antes y después'; Foreground = '#F5B400'; FontWeight = 'SemiBold'; FontSize = 14; Margin = '2,14,2,4' }))
        foreach ($f in $script:Gui.Measure) { [void]$p.Children.Add((New-JuicerFindingCard $f)) }
    }
    $top = @($Findings | Where-Object { $_.Severity -in 'Alto', 'Medio' } | Sort-Object { $script:SeverityOrder[$_.Severity] })
    if ($top.Count -gt 0) {
        [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = 'Lo que más rinde arreglar'; Foreground = '#F5B400'; FontWeight = 'SemiBold'; FontSize = 14; Margin = '2,14,2,4' }))
        foreach ($f in $top) { [void]$p.Children.Add((New-JuicerFindingCard $f)) }
    } elseif (@($Findings).Count -gt 0) {
        [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = 'No hay nada grave. «Aplicar lo recomendado» exprime lo que queda.'; Foreground = '#4CC38A'; Margin = '2,14,2,4' }))
    }
    $area = ''
    foreach ($f in @($Findings | Where-Object { $_.Severity -notin 'Alto', 'Medio' })) {
        if ($f.Area -ne $area) {
            $area = $f.Area
            [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = $area; Foreground = '#F5B400'; FontWeight = 'SemiBold'; FontSize = 14; Margin = '2,14,2,4' }))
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
        [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = $headers[$class]; Foreground = '#F5B400'; FontWeight = 'SemiBold'; FontSize = 14; Margin = '2,12,2,4' }))
        $wrap = New-JuicerUi WrapPanel
        foreach ($a in $in) {
            $row = New-JuicerUi StackPanel @{ Orientation = 'Horizontal' }
            [void]$row.Children.Add((New-JuicerUi TextBlock @{ Text = $a.Title }))
            if ($a.Need) { [void]$row.Children.Add((New-JuicerUi TextBlock @{ Text = '  necesaria aquí'; Foreground = '#F5B400' })) }
            $cb = New-JuicerUi CheckBox @{ Content = $row; Tag = $a.Name; Width = 330; ToolTip = (New-JuicerTip @($a.What, $(if ($a.Need) { "Necesaria aquí: $($a.Need)" }), $(if ($a.Retired) { "$($a.Retired): puede que no se pueda volver a instalar." }))) }
            $script:Gui.AppChecks[$a.Name] = @{ Check = $cb; App = $a }
            [void]$wrap.Children.Add($cb)
        }
        [void]$p.Children.Add($wrap)
    }
    foreach ($t in @(Get-JuicerCatalog | Where-Object { $_.Category -eq 'Apps' })) {
        $s = $script:Gui.Snapshot.States[$t.Id]
        if (-not $s -or $s.State -notin 'Pendiente', 'Parcial') { continue }
        [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = 'Otros'; Foreground = '#F5B400'; FontWeight = 'SemiBold'; FontSize = 14; Margin = '2,12,2,4' }))
        $cb = New-JuicerUi CheckBox @{ Content = $t.Title; Tag = $t.Id; ToolTip = (Get-JuicerGuiTweakTip $t) }
        $script:Gui.AppChecks[$t.Id] = @{ Check = $cb; Tweak = $t }
        [void]$p.Children.Add($cb)
    }
    foreach ($k in $keep) { if ($script:Gui.AppChecks.ContainsKey($k)) { $script:Gui.AppChecks[$k].Check.IsChecked = $true } }
    if ($script:Gui.AppChecks.Count -eq 0) {
        [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = 'No queda instalada ninguna de las apps que Win Juicer sabe quitar.'; Foreground = '#4CC38A'; Margin = '2,12' }))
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
        [void]$col.Children.Add((New-JuicerUi TextBlock @{ Text = $cat; Foreground = '#F5B400'; FontWeight = 'SemiBold'; FontSize = 14; TextWrapping = 'Wrap'; Margin = '2,10,2,4' }))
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
    if (@($Items).Count -eq 0) { [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = 'No hay nada configurado para arrancar al iniciar sesión.'; Foreground = '#4CC38A' })); return }
    # What has been clicked and is still waiting shows as it was left, not as it was read.
    $waiting = @{}
    foreach ($q in $script:Gui.Queue) { if ($q.Work -eq 'Startup' -and $q.Arguments.Item) { $waiting[[string]$q.Arguments.Item.Id] = [bool]$q.Arguments.Enable } }
    # What is on first, and among that the entries Windows measured slowing the boot, slowest first.
    foreach ($i in @($Items | Sort-Object { -not $_.Enabled }, { -[double]$_.BootDelay }, { $_.Name })) {
        $row = New-JuicerUi StackPanel @{ Orientation = 'Horizontal' }
        [void]$row.Children.Add((New-JuicerUi TextBlock @{ Text = $i.Name; Width = 280; TextTrimming = 'CharacterEllipsis' }))
        [void]$row.Children.Add((New-JuicerUi TextBlock @{ Text = $i.Source; Foreground = '#9A9AA5'; Width = 190 }))
        $vc = @{ Prescindible = '#4CC38A'; Opcional = '#F5B400'; Necesario = '#4EA1FF' }
        [void]$row.Children.Add((New-JuicerUi TextBlock @{ Text = $(if ($i.Verdict) { $i.Verdict.ToLowerInvariant() } else { '' }); Foreground = $(if ($i.Verdict) { $vc[$i.Verdict] } else { '#9A9AA5' }); Width = 100 }))
        # Seconds Windows itself measured this entry holding the boot back; nothing when it has no data.
        $delay = Format-JuicerBootDelay $i.BootDelay
        $slow = Test-JuicerBootDelaySlow $i.BootDelay
        [void]$row.Children.Add((New-JuicerUi TextBlock @{ Text = $delay; Foreground = $(if ($slow) { '#F5B400' } else { '#9A9AA5' }); FontWeight = $(if ($slow) { 'SemiBold' } else { 'Normal' }); Width = 64 }))
        [void]$row.Children.Add((New-JuicerUi TextBlock @{ Text = $i.Command; Foreground = '#6E6E78'; TextTrimming = 'CharacterEllipsis'; MaxWidth = 480 }))
        $delayTip = if ($delay) { "Windows midió que $($i.Name) retrasó el arranque unos $delay (últimos 30 días, Diagnostics-Performance)." }
        # Apps from the Store: only Windows can change them, and the box says where.
        $how = if ($i.ReadOnly -and $i.How -and -not (Test-JuicerContains $i.Why $i.How)) { [string]$i.How } else { '' }
        $on = if ($waiting.ContainsKey([string]$i.Id)) { $waiting[[string]$i.Id] } else { [bool]$i.Enabled }
        $cb = New-JuicerUi CheckBox @{ Content = $row; Tag = $i; IsChecked = $on; ToolTip = (New-JuicerTip @($how, $i.Why, $delayTip, $i.Command)) }
        if ($i.ReadOnly) {
            $cb.IsEnabled = $false
            ('System.Windows.Controls.ToolTipService' -as [type])::SetShowOnDisabled($cb, $true)
        }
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
    $c.UndoNote.Text = "Deshacer devuelve cada cambio a como estaba antes de que Win Juicer lo tocara por primera vez. Las apps quitadas se reinstalan desde Microsoft Store. Diario: $(Get-JuicerJournalPath)"
    if ($journal.Count -eq 0) {
        [void]$c.UndoPanel.Children.Add((New-JuicerUi TextBlock @{ Text = 'No hay cambios de Win Juicer que deshacer.'; Foreground = '#4CC38A' }))
        return
    }
    foreach ($e in $journal) {
        $when = ''
        try { $when = ([datetime]$e.AppliedAt).ToString('g') } catch { $when = [string]$e.AppliedAt }
        $row = New-JuicerUi StackPanel @{ Orientation = 'Horizontal' }
        [void]$row.Children.Add((New-JuicerUi TextBlock @{ Text = $e.Title; Width = 520; TextTrimming = 'CharacterEllipsis' }))
        [void]$row.Children.Add((New-JuicerUi TextBlock @{ Text = $when; Foreground = '#9A9AA5' }))
        $cb = New-JuicerUi CheckBox @{ Content = $row; Tag = $e.Id; IsChecked = [bool]($keep -contains $e.Id) }
        $script:Gui.UndoChecks[$e.Id] = $cb
        [void]$c.UndoPanel.Children.Add($cb)
    }
}

function Show-JuicerGuiMyths {
    $p = $script:Gui.C.MythsPanel
    $p.Children.Clear()
    [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = 'Los «trucos» que circulan y Win Juicer no hace, o hace de otra forma. O no hacen nada medible, o rompen algo, o las dos cosas.'; Foreground = '#9A9AA5'; TextWrapping = 'Wrap'; Margin = '2,8,2,4' }))
    foreach ($m in (Get-JuicerMyths)) {
        [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = "× $($m.Title)"; Foreground = '#F5B400'; FontWeight = 'SemiBold'; TextWrapping = 'Wrap'; Margin = '2,12,2,2' }))
        [void]$p.Children.Add((New-JuicerUi TextBlock @{ Text = $m.Why; TextWrapping = 'Wrap'; Foreground = '#C8C8D0'; Margin = '14,0,2,0' }))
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

# Brief: a preference that went well is said in the status bar, so clicking three of them is not
# closing three messages.
function Show-JuicerGuiResults {
    param([object[]]$Results, $RestorePoint, [switch]$Brief, [switch]$Undo)
    $text = Format-JuicerResultsText $Results
    $later = Format-JuicerGuiOnClose $Results ([bool]$Undo)
    if ($later) { $text += "`n`n$later" }
    if ($RestorePoint) { $text = $RestorePoint.Message + "`n`n" + $text }
    $kind = if (@($Results | Where-Object { $_.Outcome -eq 'Error' }).Count -gt 0) { 'Warning' } else { 'Information' }
    $fine = @($Results | Where-Object { $_.Outcome -notin 'Aplicado', 'Deshecho', 'YaEstaba' -or $_.Message }).Count -eq 0
    if ($Brief -and $fine -and @($Results).Count -gt 0) {
        # One that goes the other way undoes «X: no» and applies «X»: it is said once.
        Set-JuicerGuiStatus ('Hecho: ' + (@($Results | ForEach-Object { ([string]$_.Title) -replace ': no$' } | Select-Object -Unique) -join ', ') + '.')
    } elseif ($text.Trim()) {
        Show-JuicerGuiMessage $text $kind | Out-Null
    }
    $done = @($Results | Where-Object { $_.Outcome -in 'Aplicado', 'Deshecho', 'NoSeMantuvo' })
    $reboot = @($done | Where-Object { $_.Reboot -eq 'Reinicio' })
    if ($reboot.Count -gt 0) { $script:Gui.C.RebootNote.Text = 'Reinicia el equipo para completar algunos cambios.' }
    if (@($done | Where-Object { $_.Reboot -eq 'Explorador' }).Count -gt 0) {
        if (Confirm-JuicerGui '¿Reinicio el Explorador ahora para ver los cambios? Se cerrarán las ventanas de carpetas.') {
            Start-JuicerGuiTask 'Reiniciando el Explorador…' 'Explorer' @{} {
                param($r)
                if ($r.Back) { Set-JuicerGuiStatus 'Explorador reiniciado.' } else { Show-JuicerGuiMessage $r.Help 'Warning' | Out-Null }
            }
        }
    }
}

# --- Actions -----------------------------------------------------------------------------

function Complete-JuicerGuiRun {
    param([hashtable]$R)
    # No restore point and something Extremo on the list: nothing has been applied yet. It had its turn
    # already, so with a yes it goes on now and not behind what was asked for later.
    if ($R.NeedsConfirm) {
        if (Confirm-JuicerGui $R.NeedsConfirm 'Warning') {
            Start-JuicerGuiTask 'Aplicando…' 'Run' $R.Arguments { param($x) Complete-JuicerGuiRun $x } -Dequeued
        } else {
            Set-JuicerGuiStatus 'No se ha aplicado nada.'
        }
        return
    }
    $script:Gui.Snapshot = Merge-JuicerGuiSnapshot $script:Gui.Snapshot $R.Snapshot
    Show-JuicerGuiTweaks
    Show-JuicerGuiUndo
    # Preferences are not in the review: changing one is no reason to do it again.
    if (-not $R.Only) { Update-JuicerGuiFindings $R.Results }
    Show-JuicerGuiHome
    if ($null -ne $R.Pending) { Update-JuicerGuiPendingWatch $R.Pending }
    Show-JuicerGuiResults $R.Results $R.Rp -Brief:([bool]$R.Only) -Undo:([bool]$R.Undo)
    # Quiet: it only redraws a card, and must not hold up what the user clicks next.
    if (Test-JuicerGuiReadyChanged $R.Results) { Start-JuicerGuiReady }
    # The rest of the catalog is read again when the clicks stop, once for all of them.
    if ($R.Snapshot.Partial) { Start-JuicerGuiLater }
    if ($script:Gui.DebloatLoaded -and @($R.Results | Where-Object { $_.Id -like 'app*' }).Count -gt 0) { Start-JuicerGuiDebloat }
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
        if (-not (Confirm-JuicerGui "EXTREMO: $($t.Title)`n`nGanas: $($t.Gain)`n`nPierdes: $($t.Cost)`n`n¿Aplicarlo?" 'Warning')) {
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
            if (-not (Confirm-JuicerGui "CON CUIDADO: quitar $($app.Title)`n`n$($app.What)`n`n¿Quitarla?" 'Warning')) {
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
        $list = (@($tweaks | ForEach-Object { '· ' + $_.Title }) + @($FpsExes | ForEach-Object { "· Volver a poner el límite de FPS de $_" })) -join "`n"
        if (-not (Confirm-JuicerGui "Se aplicará:`n`n$list`n`n¿Seguir?")) { return }
    }
    $verb = if ($Simulate) { 'Simulando…' } else { 'Aplicando…' }
    $do = @($tweaks | ForEach-Object { $_.Id })
    # The key: the same button twice while something else runs is once.
    $key = "$verb|" + ((@($do) + @($FpsExes) | Sort-Object) -join ',')
    Start-JuicerGuiTask $verb 'Run' @{ Ids = $do; Simulate = [bool]$Simulate; RestorePoint = [bool]$script:Gui.C.ChkRestorePoint.IsChecked; FpsExes = @($FpsExes) } { param($r) Complete-JuicerGuiRun $r } -Key $key
}

function Start-JuicerGuiAudit {
    param([switch]$Quiet)
    # Already running (the first review is quiet and may still be going): do not queue it twice.
    if ($script:Gui.AuditRunning) { if (-not $Quiet) { Set-JuicerGuiStatus 'La revisión del equipo ya está en marcha…' }; return }
    $script:Gui.AuditRunning = $true
    Show-JuicerGuiHome
    Start-JuicerGuiTask 'Revisando el equipo…' 'Audit' @{} {
        param($r)
        $script:Gui.AuditRunning = $false
        $script:Gui.Findings = @($r.Findings)
        Show-JuicerGuiAudit $script:Gui.Findings
        Show-JuicerGuiHome
        Set-JuicerGuiStatus 'Diagnóstico terminado.'
    } -Quiet:$Quiet -Failed { $script:Gui.AuditRunning = $false; Show-JuicerGuiHome }
}

function Start-JuicerGuiReady {
    param([hashtable]$Arguments = @{})
    Start-JuicerGuiTask 'Revisando si todo está listo para jugar…' 'Ready' $Arguments {
        param($r)
        $script:Gui.ReadyLines = @($r.Ready)
        if ($r.Changes) { $script:Gui.Snapshot.Changes = $r.Changes; $script:Gui.ChangesPending = $false; $script:Gui.DetailId = $null }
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
        if (@($r.Snapshot.Changes.Keys).Count -gt 0) { $script:Gui.ChangesPending = $false; $script:Gui.DetailId = $null }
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
    foreach ($x in @($S.Protected)) {
        [void]$p.Children.Add((New-JuicerFindingCard (New-JuicerFinding 'Juegos' 'Alto' "$($x.Name) falló después de optimizarlo" (Format-JuicerSafeNote $x $x.Name))))
    }
    foreach ($x in @($S.Warned)) {
        $w = Format-JuicerSafetyWarning $x
        [void]$p.Children.Add((New-JuicerFindingCard (New-JuicerFinding 'Juegos' $(if ($x.Worse) { 'Medio' } else { 'Info' }) $w.Title $w.Detail)))
    }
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
    $bad = @($res | Where-Object { $_.Outcome -eq 'Error' })
    if ($bad.Count -gt 0) { Show-JuicerGuiMessage (@($bad | ForEach-Object { '{0}: {1}' -f $_.Title, $_.Message } | Select-Object -Unique) -join "`n") 'Warning' | Out-Null }
    $done = @($res | Where-Object { $_.Outcome -in 'Aplicado', 'Deshecho', 'YaEstaba' })
    if ($done.Count -gt 0) { Set-JuicerGuiStatus ('Juego cerrado; aplicado: ' + (@($done | ForEach-Object { $_.Title }) -join '; ') + '.') }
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

# The cover, full size; without one, a colour from the name with the game's
# icon, if there is one, and its name.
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
            $icon.VerticalAlignment = 'Center'; $icon.Margin = '0,0,0,40'
            [void]$grid.Children.Add($icon)
        }
    }
    [void]$grid.Children.Add((New-JuicerUi TextBlock @{ Text = $Game.Name; TextWrapping = 'Wrap'; TextAlignment = 'Center'; VerticalAlignment = 'Bottom'; Margin = '8,0,8,14'; FontWeight = 'SemiBold'; FontSize = 14; Foreground = '#E8E8E8' }))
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
        $b.Child = New-JuicerUi TextBlock @{ Text = $badge[0]; Foreground = $badge[1]; FontSize = 11; FontWeight = 'SemiBold' }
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
        $head = New-JuicerUi TextBlock @{ Text = ('{0}  ·  {1}' -f $grp.Name, @($grp.Games).Count); Foreground = '#F5B400'; FontWeight = 'SemiBold'; FontSize = 15; Margin = '4,12,4,2' }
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
    $introSeen = $true
    try { $introSeen = [bool](Read-JuicerUiPrefs).GameIntroSeen } catch { Write-JuicerLog "Sin preferencias de la ventana: $_" }
    @{
        Game = $g; Engine = (Get-JuicerFpsBackend); Priority = (Get-JuicerPacerPriority $exe); Manual = (Get-JuicerPacerFps $exe); ReflexNote = $reflex
        Auto = $(if ($auto) { @{ Fps = $auto.Fps; Why = $auto.Why; Calibrated = [bool]$auto.Calibrated } } else { $null })
        Competitive = (Test-JuicerCompetitiveGame $exe); TwoGpus = ((Get-JuicerGpuCount) -ge 2)
        Last = $(if ($last) { @{ Date = $last.Date; AvgFps = $last.AvgFps; Low1 = $last.Low1; Steady = $last.Steady; JitterMs = $last.JitterMs; InputLatency = $last.InputLatency; Latency = $last.Latency } } else { $null })
        Chart = (Get-JuicerFrameChart $exe); Tips = $tips; Cover = $cover
        CalAge = $(if ($g.CalFps -and $g.CalState -eq 'Activa') { Get-JuicerCalibrationAge $g.CalDate $g.CalFps -Changes @($g.CalChanges) } elseif ($g.CalFps -and $g.CalState -eq 'OtroMonitor') { @{ Sentence = 'Calibración de otro monitor o modo: no se usa ahora.' } } else { $null })
        MeasureWarn = (Get-JuicerFrameGenMeasureWarning $exe)
        Running = (Test-JuicerGameRunning $exe); Safe = (Get-JuicerGameSafe $exe); Minimal = [bool]$g.Minimal
        AntiCheat = $ac; AntiCheatNote = (Get-JuicerAntiCheatNote $ac (Get-JuicerFpsBackend))
        Effective = $eff; Applied = (Format-JuicerPacerApplied $exe)
        IntroSeen = $introSeen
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
    Disable-JuicerGuiGameControls
    $c.GalleryPage.Visibility = 'Collapsed'
    $c.GamePage.Visibility = 'Visible'
    Start-JuicerGuiGameRead
}

# Off until the game is read: they still show the state of the one before, and a click on them would
# do to this one the opposite of what is seen.
function Disable-JuicerGuiGameControls {
    foreach ($n in 'GamePacerOn', 'GamePacerBox', 'GameGpuOn', 'GamePrioOn') { $script:Gui.C[$n].IsEnabled = $false }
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

# The one-time explainer on the game page: short, in plain words.
$script:GameIntroText = "Antes de empezar, tres cosas:`n· VRR (G-SYNC o FreeSync) hace que tu monitor cambie sus Hz al ritmo del juego, así que no hay cortes ni esperas mientras el juego no pase de los Hz.`n· El frame pacer le pone al juego un tope de FPS constante, un poco por debajo de esos Hz: los fotogramas llegan parejos y no se forma cola delante de la gráfica, que es lo que añade latencia.`n· Por eso a 180 Hz el tope es 171 y no 180: es Hz − Hz²/3600, la cifra de NVIDIA Reflex. Justo en los 180, la V-Sync haría esperar a un fotograma adelantado y la frecuencia variable podría salirse de su rango."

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
    $script:Gui.SettingPage = $true
    try {
        $c.GamePacerOn.IsChecked = [bool]$g.Fps
        $c.GamePacerOn.IsEnabled = $engine -and (-not $shared -or [bool]$g.Fps)
        $c.GamePacerBox.IsEnabled = $engine -and -not $shared
        $c.BtnGameInstallRtss.Visibility = $(if ($engine -or $shared) { 'Collapsed' } else { 'Visible' })
        $c.GamePacerNote.Text = if ($shared) {
            Get-JuicerSharedExeNote ([string]$g.ExeName)
        } elseif (-not $engine) {
            'Para marcar el ritmo hace falta una gráfica NVIDIA o RivaTuner Statistics Server, que es gratis: instálalo, ábrelo una vez y vuelve aquí.'
        } elseif ($g.Fps) {
            ('Activo: {0} FPS, un fotograma cada {1:N2} ms. Se aplica solo cada vez que abres el juego, {2}.' -f $g.Fps, (1000 / $g.Fps), $(if ($P.Engine -eq 'rtss') { 'con el enganche de RivaTuner' } else { 'desde el driver, sin inyectar nada en él' })) + $(if ($P.Minimal) { ' Modo prudente: sólo el límite.' } else { '' }) + $(if ($P.ReflexNote) { " $($P.ReflexNote)" } else { '' }) + $(if ($P.AntiCheatNote -and $P.Engine -ne 'rtss') { " $($P.AntiCheatNote)" } else { '' })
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
        $c.GameWhyText.Text = $(if ($P.Auto) { [string]$P.Auto.Why } else { '' })
        $c.GameWhyText.Visibility = 'Collapsed'
        $c.BtnGameWhy.Visibility = $(if ($P.Auto) { 'Visible' } else { 'Collapsed' })
        $c.GameRateAuto.IsChecked = [int]$P.Manual -le 0
        $c.GameRateManual.IsChecked = [int]$P.Manual -gt 0
        $c.GameFps.Text = $(if ([int]$P.Manual -gt 0) { [string]$P.Manual } else { '' })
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
    if ($P.Running) { $notes += 'El juego está abierto: lo que cambies del frame pacer se aplicará en cuanto lo cierres. Win Juicer no toca el perfil de un juego en marcha, para que no se congele.' }
    elseif ($g.Waiting) { $notes += 'Hay un cambio del frame pacer esperando: se aplica en unos segundos.' }
    $script:Gui.GameMeasureWarn = [string]$P.MeasureWarn
    if ($P.MeasureWarn) { $notes += $P.MeasureWarn }
    if ($P.Engine -eq 'rtss' -and $P.AntiCheatNote) { $notes += $P.AntiCheatNote }
    # What holds the rate under what is asked, and what was put in the game.
    $c.GameEffectiveText.Text = [string]$P.Effective
    $c.GameEffectiveText.Visibility = $(if ($P.Effective) { 'Visible' } else { 'Collapsed' })
    $c.GameAppliedText.Text = [string]$P.Applied
    $c.GameAppliedText.Visibility = $(if ($P.Applied) { 'Visible' } else { 'Collapsed' })
    # Said once: what VRR is, what the pacer does, why 171 and not 180. Dismissed for good.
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
    $c.GameTipsPanel.Children.Clear()
    foreach ($f in @($P.Tips)) { [void]$c.GameTipsPanel.Children.Add((New-JuicerFindingCard $f)) }
}

# What each control of the page is about: with two clicks on the same one waiting, only the last counts.
# «Optimizar», «Quitar», the .exe and hiding it have none: each one is done, in its order.
$script:GameActionAbout = @{
    PacerOn = 'pacer'; PacerOff = 'pacer'; Prioridad = 'prioridad'; Fps = 'fps'; Prudente = 'prudente'
    GpuOn = 'gpu'; GpuOff = 'gpu'; PrioOn = 'prio'; PrioOff = 'prio'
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
        $wait = @($r.Results | Where-Object { $_.Outcome -eq 'Pendiente' })
        Set-JuicerGuiStatus $(if ($wait.Count -gt 0) { 'El juego está abierto: el cambio se aplicará en cuanto lo cierres.' } else { 'Hecho: se aplica solo cada vez que abras el juego.' })
    }
}

# How long the measurement lasts: what is chosen next to «Calibrar» (60, 90 or 120 s).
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
    $what = if ($Work -eq 'GameCalibrate') { 'calibrar' } else { 'medir' }
    $secs = Get-JuicerGuiGameSeconds
    $fgWarn = if ($script:Gui.GameMeasureWarn) { "`n`n$($script:Gui.GameMeasureWarn)" } else { '' }
    $tail = if ($Work -eq 'GameCalibrate') { 'Win Juicer te propondrá un ritmo y no cambiará nada hasta que aceptes.' } else { 'Win Juicer te avisará al terminar.' }
    if (-not (Confirm-JuicerGui "Para $what $($g.Name):`n`n1. Ten el juego abierto, ya jugando, en tu escena más exigente y habitual (no un menú) y sin Alt-Tab durante toda la medida.`n2. Pulsa Sí y vuelve al juego antes de 10 segundos.`n3. Juega con normalidad $secs segundos.$fgWarn`n`n$tail ¿Empezar?")) { return }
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
        Set-JuicerGuiStatus 'Terminado: el resultado está en la página del juego, en «Medir».'
        # A calibration only proposes: it is applied here, when the person says so.
        $proposal = Get-JuicerCalibrationProposal @($r.Findings)
        if ($proposal) { Invoke-JuicerGuiCalibrationProposal $proposal $r.Page.Game }
    }
}

# What a calibration found, to accept or drop: nothing has changed yet. Yes applies it (and offers to
# verify it); No drops it.
function Invoke-JuicerGuiCalibrationProposal {
    param([hashtable]$Proposal, [hashtable]$Game)
    $text = "Propuesta para $($Game.Name): de $($Proposal.Old) a $($Proposal.New) FPS.`n`n$($Proposal.Why)`n`nTodavía no se ha cambiado nada. Sí = Aplicar, No = Descartar. ¿Aplicar $($Proposal.New) FPS?"
    if (-not (Confirm-JuicerGui $text)) { Set-JuicerGuiStatus 'Propuesta descartada: no se ha cambiado nada.'; return }
    Start-JuicerGuiTask "Aplicando $($Proposal.New) FPS a $($Game.Name)…" 'GameCalApply' @{ Game = $Game.Clone(); Proposal = $Proposal } -First -Failed { Start-JuicerGuiGameRead } -Done {
        param($r)
        $script:Gui.Verify = @{ GameId = $r.Page.Game.Id; Proposal = $r.Proposal }
        Show-JuicerGuiGamePage $r.Page
        if (Test-JuicerGuiGameShown $r.Page.Game.Id) {
            $p = $script:Gui.C.GameMeasurePanel
            $i = 0
            foreach ($f in @($r.Findings)) { $p.Children.Insert($i, (New-JuicerFindingCard $f)); $i++ }
        }
        Show-JuicerGuiUndo
        Show-JuicerGuiHome
        Update-JuicerGuiPendingWatch $r.Pending
        Set-JuicerGuiStatus 'Calibrado. Pulsa «Verificar (45 s)» cuando el juego esté abierto con el ritmo nuevo.'
        Show-JuicerGuiMessage "Ritmo aplicado: $($r.Proposal.New) FPS.`n`nPara comprobarlo: si el juego estaba abierto, ciérralo y ábrelo (el ritmo nuevo se pone al cerrarlo), vuelve a tu escena exigente y pulsa «Verificar (45 s)» en esta página." | Out-Null
    }
}

# Verifying what was just applied: 45 s at the new rate. A step down (it still misses) comes back as a new proposal.
function Start-JuicerGuiGameVerify {
    $g = $script:Gui.Game
    $v = $script:Gui.Verify
    if (-not $g -or -not $v -or $v.GameId -ne $g.Id) { return }
    if (-not (Confirm-JuicerGui "Para verificar $($g.Name) a $($v.Proposal.New) FPS:`n`n1. El juego tiene que haber arrancado con el ritmo nuevo: si estaba abierto al aplicarlo, ciérralo y ábrelo.`n2. Ponte en la misma escena exigente de antes (no un menú), sin Alt-Tab.`n3. Pulsa Sí y vuelve al juego antes de 10 segundos; juega con normalidad 45 segundos.`n`n¿Empezar?")) { return }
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
        Set-JuicerGuiStatus 'Verificación terminada: el resultado está en la página del juego, en «Medir».'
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
        $ok = @($res | Where-Object { $_.Outcome -in 'Aplicado', 'YaEstaba', 'Deshecho' })
        $bad = @($res | Where-Object { $_.Outcome -in 'Error', 'NoAplica' })
        if ($bad.Count -gt 0) {
            # The same reason for every game (no frame pacer engine) is said once.
            $why = @($bad | ForEach-Object { if ($_.Outcome -eq 'NoAplica') { [string]$_.Message } else { '{0}: {1}' -f $_.Title, $_.Message } } | Select-Object -Unique)
            Show-JuicerGuiMessage ($why -join "`n") 'Warning' | Out-Null
        }
        Show-JuicerGuiUndo
        Show-JuicerGuiHome
        $wait = @($res | Where-Object { $_.Outcome -eq 'Pendiente' })
        Set-JuicerGuiStatus ($(if ($res.Count -gt 0) { "Juegos optimizados ($(Format-JuicerCount $ok.Count 'cambio')): se aplica solo cada vez que los abras." } else { 'Juegos al día.' }) + $(if ($wait.Count -gt 0) { " $(Format-JuicerCount $wait.Count 'juego abierto' 'juegos abiertos'): al cerrarse." } else { '' }))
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

function Show-JuicerGuiLimiter {
    param([hashtable]$L)
    if (-not $L) { return }
    $c = $script:Gui.C
    if ($L.Unread) { $c.LimitNote.Text = [string]$L.Unread; return }
    $lines = @("Marca el ritmo con: $(Format-JuicerFpsBackend $L.Backend).$(if (-not $L.Backend) { ' Pulsa «Instalar RivaTuner», aquí abajo.' })")
    if ($L.Monitor) { $lines += "Tu pantalla: $($L.Monitor)." }
    if ($L.Cap) { $lines += "Ritmo recomendado: $($L.Cap.Fps) FPS$(if ($L.Cap.Exact -gt 0 -and $L.Backend -eq 'rtss') { ' ({0:N2} con RivaTuner)' -f $L.Cap.Exact }). $($L.Cap.Why) En la página de cada juego, «Calibrar» lo ajusta a lo que tu PC sostiene de verdad." }
    $c.LimitNote.Text = $lines -join ' '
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

function Start-JuicerGuiLimiter {
    param([string[]]$Add = @(), [string[]]$Remove = @(), [switch]$Recalc, [string]$Engine = '', [switch]$Forget, [hashtable]$Priority)
    # Choosing the engine, recalculating and forgetting: the same one twice is once, with its last value.
    $key = if ($Add.Count -gt 0 -or $Remove.Count -gt 0 -or $Priority) { '' } elseif ($Engine) { 'pacer|motor' } elseif ($Forget) { 'pacer|olvidar' } else { 'pacer|recalcular' }
    Start-JuicerGuiTask 'Aplicando el frame pacer…' 'Limiter' -Key $key -Arguments @{ Add = $Add; Remove = $Remove; Fps = 0; Recalc = [bool]$Recalc; Engine = $Engine; Forget = [bool]$Forget; Priority = $Priority } -Done {
        param($r)
        Show-JuicerGuiLimiter $r.Limiter
        $bad = @($r.Results | Where-Object { $_.Outcome -in 'Error', 'NoAplica' })
        if ($bad.Count -gt 0) { Show-JuicerGuiMessage (($bad | ForEach-Object { '{0}: {1}' -f $_.Title, $_.Message }) -join "`n") 'Warning' | Out-Null }
        Show-JuicerGuiUndo
        Update-JuicerGuiPendingWatch $r.Pending
        $wait = @($r.Results | Where-Object { $_.Outcome -eq 'Pendiente' })
        Set-JuicerGuiStatus ('Frame pacer actualizado: se aplica solo cada vez que abras esos juegos.' + $(if ($wait.Count -gt 0) { " $(Format-JuicerCount $wait.Count 'juego abierto' 'juegos abiertos') lo recibirá$(if ($wait.Count -ne 1) { 'n' }) al cerrarse." } else { '' }))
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
    if (-not (Confirm-JuicerGui (Format-JuicerUndoAllConfirm $journal -ActiveTasks @($Tasks | Where-Object { $_ })))) { return }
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
    if (-not $ask -or -not (Confirm-JuicerGui $ask)) { return }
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

function Register-JuicerGuiHandlers {
    $c = $script:Gui.C
    $h = @{
        BtnAudit              = { Start-JuicerGuiAudit }
        BtnMeasure            = { Start-JuicerGuiMeasure $false }
        BtnFineSave           = {
            $c = $script:Gui.C
            $cpu = ([string]$c.FineCpu.Text).Trim(); $gpu = ([string]$c.FineGpu.Text).Trim()
            if (-not $cpu -and -not $gpu) { Show-JuicerGuiMessage 'Escribe qué has aplicado al procesador, a la gráfica o a los dos.' | Out-Null; return }
            $tool = if ($c.FineGpuTool.SelectedItem) { [string]$c.FineGpuTool.SelectedItem.Tag } else { '' }
            Start-JuicerGuiFineTune @{ Save = $true; Cpu = $cpu; Gpu = $gpu; Tool = $tool; Watch = [bool]$c.FineWatch.IsChecked }
        }
        BtnFineForget         = {
            if (-not (Confirm-JuicerGui '¿Olvidar tu ajuste apuntado y dejar de comprobarlo al iniciar sesión? No cambia nada en la BIOS ni en la gráfica.')) { return }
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
            if (-not (Confirm-JuicerGui '¿Empezar la comparación desde ahora? La medida inicial anterior se descarta.')) { return }
            Start-JuicerGuiMeasure $true
        }
        BtnUpdateNow          = {
            $u = $script:Gui.Update
            if (-not $u) { return }
            # The window does not close while something is being changed: said before asking.
            if ((Get-JuicerGuiCloseState).Action -eq 'Refuse') { Show-JuicerGuiMessage 'Win Juicer está trabajando. Espera a que termine y vuelve a pulsar «Actualizar ahora».' 'Warning' | Out-Null; return }
            if (-not (Confirm-JuicerGui "Hay otra versión publicada ($($u.Latest)); tienes la $($u.Local)`n`nSe abrirá una ventana de PowerShell con la orden publicada:`n`n$($u.Command)`n`nDescarga la versión nueva, comprueba que es exactamente la publicada (SHA256) y la abre; antes te pide permisos de administrador. Win Juicer se cerrará ahora. Lo que has cambiado se queda como está, y sigue en Deshacer.`n`n¿Actualizar ahora?")) { return }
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
        BtnUpdateCopy         = {
            ('System.Windows.Clipboard' -as [type])::SetText($script:OneLineCommand)
            Set-JuicerGuiStatus 'Orden copiada. Cierra Win Juicer, abre PowerShell y pégala.'
        }
        BtnAuditSave          = {
            if (@($script:Gui.Findings).Count -eq 0) { Show-JuicerGuiMessage 'El diagnóstico todavía no ha terminado.' | Out-Null; return }
            $p = Save-JuicerAuditReport '' (Format-JuicerHardwareSummary $script:Gui.Hw) $script:Gui.Findings
            Show-JuicerGuiMessage "Informe guardado en el escritorio:`n$p" | Out-Null
        }
        BtnLibRefresh         = { Start-JuicerGuiGames }
        BtnLimitRecalc        = { Start-JuicerGuiLimiter -Recalc }
        BtnPacerForget        = {
            if (-not (Confirm-JuicerGui '¿Olvidar lo que encontró la calibración y volver al ritmo recomendado para tu monitor?')) { return }
            Start-JuicerGuiLimiter -Forget
        }
        BtnGamesOptimize      = {
            $games = @($script:Gui.Games | Where-Object { -not $_.Hidden })
            if ($games.Count -eq 0) { Show-JuicerGuiMessage 'Todavía no hay juegos en la galería.' | Out-Null; return }
            if (-not (Confirm-JuicerGui "$(if ($games.Count -eq 1) { 'A tu juego' } else { "A tus $($games.Count) juegos" }): el frame pacer a la medida de tu monitor y, si tienes dos gráficas, la potente.`n`nSe aplica solo cada vez que abras cada juego, sin inyectar nada en él, y se puede deshacer. ¿Seguir?")) { return }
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
            if (-not (Confirm-JuicerGui ("Copia de $($backups[0].Date).`n`n" + (Get-JuicerNvRestoreWarning) + "`n`n¿Restaurar?") 'Warning')) { return }
            Start-JuicerGuiTask 'Restaurando los perfiles de NVIDIA…' 'NvRestore' @{} {
                param($r)
                Show-JuicerGuiMessage $r.Restore.Message $(if ($r.Restore.Ok) { 'Information' } else { 'Warning' }) | Out-Null
                Set-JuicerGuiStatus 'Listo.'
            }
        }
        BtnGameOptimize       = { Start-JuicerGuiGameAction 'Optimizar' }
        BtnGameClear          = {
            $g = $script:Gui.Game
            if (-not $g -or -not (Confirm-JuicerGui "¿Quitar a $($g.Name) todo lo que le puso Win Juicer (frame pacer, gráfica, prioridad)?")) { return }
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
            if ($t -notmatch '^\d+$' -or [int]$t -lt 20 -or [int]$t -gt 1000) { Show-JuicerGuiMessage 'Escribe un número de 20 a 1000.' | Out-Null; return }
            Start-JuicerGuiGameAction 'Fps' ([int]$t)
        }
        BtnGameCalibrate      = { Start-JuicerGuiGameMeasure 'GameCalibrate' }
        BtnGameVerify         = { Start-JuicerGuiGameVerify }
        BtnGameMeasure        = { Start-JuicerGuiGameMeasure 'GameMeasure' }
        BtnGameInstallRtss    = {
            if (-not (Test-JuicerWinget)) { Show-JuicerGuiMessage 'Para instalarlo desde aquí hace falta winget: instala o actualiza «Instalador de aplicación» desde Microsoft Store. También puedes descargarlo de guru3d.com.' 'Warning' | Out-Null; return }
            Start-JuicerWinget 'install' @('Guru3D.RTSS')
            Show-JuicerGuiMessage 'RivaTuner se está instalando en su propia ventana. Cuando acabe, ábrelo una vez (se queda en la bandeja, junto al reloj) y pulsa «Volver a buscar» en Juegos: Win Juicer lo usará para marcar el ritmo.' | Out-Null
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
            if (-not (Confirm-JuicerGui "EXTREMO: Defender dejará de analizar al abrirse los archivos de:`n`n$list`n`nUn archivo malicioso ahí dentro no se detectaría al abrirse. ¿Seguir?" 'Warning')) { return }
            $games = @($sel | ForEach-Object { @{ Kind = 'defender'; Path = $_.Path; Launcher = $_.Launcher } })
            Start-JuicerGuiTask 'Añadiendo exclusiones…' 'Run' @{ Games = $games } { param($r) Complete-JuicerGuiRun $r; Start-JuicerGuiGames }
        }
        BtnAuditRecommended   = {
            $ids = Get-JuicerSelection 'Recomendado' @(Get-JuicerCatalog) $script:Gui.Snapshot.States $script:Gui.Advice
            if ($ids.Count -eq 0) { Show-JuicerGuiMessage 'Ya tienes aplicado todo lo recomendado para este equipo.' | Out-Null; return }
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
            Start-JuicerGuiUndo $ids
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
            $n = @($cfg.Tweaks).Count + $cfg.Toggles.Count + @($cfg.Apps).Count + $(if ($cfg.Dns) { 1 } else { 0 })
            if ($n -eq 0) { Show-JuicerGuiMessage 'No queda nada que aplicar de esa configuración.' | Out-Null; return }
            $text = "Se aplicará:`n`n$(Format-JuicerConfigSummary $cfg)"
            $text += "`n`nLo que no aplique en este equipo se saltará solo. ¿Seguir?"
            if (-not (Confirm-JuicerGui $text)) { return }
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
            $warn = @($apps | Where-Object { $script:Gui.AppChecks[$_].App.Need } | ForEach-Object { "· $($script:Gui.AppChecks[$_].App.Title): $($script:Gui.AppChecks[$_].App.Need)" })
            $careful = @($apps | Where-Object { $script:Gui.AppChecks[$_].App.Class -eq 'Cuidado' } | ForEach-Object { "· $($script:Gui.AppChecks[$_].App.Title): $($script:Gui.AppChecks[$_].App.What)" })
            $text = "Se quitará:`n`n" + (@($tags | ForEach-Object { if ($script:Gui.AppChecks[$_].App) { '· ' + $script:Gui.AppChecks[$_].App.Title } else { '· ' + $script:Gui.AppChecks[$_].Tweak.Title } }) -join "`n")
            if ($careful.Count -gt 0) { $text += "`n`nCon cuidado:`n" + ($careful -join "`n") }
            if ($warn.Count -gt 0) { $text += "`n`nTu equipo las usa:`n" + ($warn -join "`n") }
            $gone = @($apps | Where-Object { $script:Gui.AppChecks[$_].App.Retired } | ForEach-Object { "· $($script:Gui.AppChecks[$_].App.Title): $($script:Gui.AppChecks[$_].App.Retired)" })
            if ($gone.Count -gt 0) { $text += "`n`nPuede que no se puedan volver a instalar:`n" + ($gone -join "`n") }
            if (-not (Confirm-JuicerGui "$text`n`n¿Seguir?" $(if ($warn.Count -or $careful.Count -or $gone.Count) { 'Warning' } else { 'Question' }))) { return }
            Start-JuicerGuiTask 'Quitando apps…' 'Run' @{ Apps = $apps; Ids = $ids; RestorePoint = [bool]$script:Gui.C.ChkRestorePoint.IsChecked } { param($r) Complete-JuicerGuiRun $r } -Key ('quitar|' + ((@($apps) + @($ids) | Sort-Object) -join ','))
        }
        BtnInstallSuggested   = { foreach ($e in $script:Gui.InstallChecks.Values) { $e.Check.IsChecked = ($e.Suggested -and -not $e.Installed) }; Update-JuicerGuiInstallCount }
        BtnInstallNone        = { foreach ($e in $script:Gui.InstallChecks.Values) { $e.Check.IsChecked = $false }; Update-JuicerGuiInstallCount }
        BtnInstall            = { Invoke-JuicerGuiWinget 'install' }
        BtnUninstall          = { Invoke-JuicerGuiWinget 'uninstall' }
        BtnUpgradeAll         = { Invoke-JuicerGuiWinget 'upgrade' }
        BtnInstalledRefresh   = { Start-JuicerGuiInstalled }
        BtnStartupRefresh     = { Start-JuicerGuiStartupList }
        BtnStartupJunk        = {
            # Not the ones only Windows can change: they would be promised and stay as they are.
            $junk = @($script:Gui.Startup | Where-Object { $_.Enabled -and $_.Verdict -eq 'Prescindible' -and -not $_.ReadOnly })
            if ($junk.Count -eq 0) { Show-JuicerGuiMessage 'No hay nada prescindible arrancando con Windows.' | Out-Null; return }
            $list = ($junk | ForEach-Object { "· $($_.Name): $($_.Why)" }) -join "`n"
            if (-not (Confirm-JuicerGui "Dejarán de arrancar con Windows (no se desinstala nada):`n`n$list`n`n¿Seguir?")) { return }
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
                if (Confirm-JuicerGui ("Esto se limpiaría ahora:`n`n" + (@($r.Lines) -join "`n") + "`n`nNo se puede deshacer, pero sólo borra lo que Windows regenera. ¿Seguir?")) {
                    Start-JuicerModuleWindow 'Invoke-JuicerCleanup' 'Win Juicer: limpieza'
                }
            } -First -Quiet
        }
        BtnOptimize           = {
            Start-JuicerGuiTask 'Mirando qué discos tienes…' 'OptimizeWarning' @{} {
                param($r)
                if (-not $r.Warn -or (Confirm-JuicerGui "$($r.Warn) ¿Seguir?")) { Start-JuicerModuleWindow 'Invoke-JuicerDriveOptimize' 'Win Juicer: optimizar unidades' }
            } -First -Quiet
        }
        BtnComponents         = { Start-JuicerModuleWindow 'Invoke-JuicerComponentCleanup' 'Win Juicer: limpiar componentes' }
        BtnRepair             = { Start-JuicerModuleWindow 'Invoke-JuicerSystemRepair' 'Win Juicer: reparar Windows' }
        BtnNetReset           = {
            # With what would be lost on this PC: an address, a gateway or a DNS set by hand.
            Start-JuicerGuiTask 'Mirando cómo está puesta tu red…' 'NetWarning' @{} {
                param($r)
                if (Confirm-JuicerGui "$($r.Warn) ¿Seguir?") { Start-JuicerModuleWindow 'Invoke-JuicerNetworkReset' 'Win Juicer: restablecer la red' }
            } -First -Quiet
        }
        BtnWuReset            = {
            if (Confirm-JuicerGui 'Detiene Windows Update, aparta su caché (renombrada, no borrada; sólo se guarda la última copia) y lo vuelve a arrancar. Para cuando se atasca o falla siempre igual. ¿Seguir?') {
                Start-JuicerModuleWindow 'Invoke-JuicerUpdateReset' 'Win Juicer: restablecer Windows Update'
            }
        }
        BtnRestorePoint       = { Start-JuicerGuiTask 'Creando punto de restauración…' 'Restore' @{} { param($r) Show-JuicerGuiMessage $r.Rp.Message | Out-Null } }
        BtnUndoChecked        = {
            $ids = Get-JuicerCheckedTags $script:Gui.UndoChecks
            if ($ids.Count -eq 0) { Set-JuicerGuiStatus 'Marca primero los cambios que quieras deshacer, o pulsa «Deshacer todo».'; return }
            Start-JuicerGuiUndo $ids
        }
        BtnUndoAll            = {
            if ((Read-JuicerJournalSafe).Count -eq 0) { return }
            # Which of its tasks are on is asked to Windows, which can take a second: not here.
            Start-JuicerGuiTask 'Mirando qué hay que deshacer…' 'ActiveTasks' @{} { param($r) Invoke-JuicerGuiUndoAll @($r.Tasks) } -First -Quiet -Key 'deshacer todo|antes'
        }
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
    $c.SearchBox.Add_TextChanged({ Set-JuicerGuiSearch })
    $c.TweakSearch.Add_TextChanged({ Set-JuicerGuiTweakFilter })
    $c.TweakLevel.Add_SelectionChanged({ Set-JuicerGuiTweakFilter })
    $c.TweakShow.Add_SelectionChanged({ Set-JuicerGuiTweakFilter })
    $c.ChkUpkeep.Add_Click({
            if ($script:Gui.SettingUpkeep) { return }
            $on = [bool]$script:Gui.C.ChkUpkeep.IsChecked
            Start-JuicerGuiTask $(if ($on) { 'Activando el mantenimiento de juegos…' } else { 'Quitando el mantenimiento de juegos…' }) 'Upkeep' @{ On = $on } -Key 'mantener' -Failed { Set-JuicerGuiUpkeep (-not $script:Gui.C.ChkUpkeep.IsChecked) } -Done {
                param($r)
                Set-JuicerGuiUpkeep ([bool]$r.Upkeep)
                Set-JuicerGuiStatus $(if ($r.Upkeep) { 'Activado: los juegos que instales se optimizarán solos al iniciar sesión.' } else { 'Mantenimiento de juegos quitado.' })
            }
        })
    $c.MonitorMode.Add_SelectionChanged({
            if ($script:Gui.SettingMode) { return }
            $item = $script:Gui.C.MonitorMode.SelectedItem
            if (-not $item) { return }
            Start-JuicerGuiTask 'Guardando cómo usas el monitor…' 'MonitorMode' @{ Mode = [string]$item.Tag } -Key 'monitor' -Done {
                param($r)
                Show-JuicerGuiLimiter $r.Limiter
                if (@($r.Limiter.Limits).Count -gt 0 -and (Confirm-JuicerGui '¿Recalcular con este modo el ritmo de los juegos que ya tienen frame pacer?')) {
                    Start-JuicerGuiLimiter -Recalc
                } else {
                    Set-JuicerGuiStatus 'Guardado. Los juegos a los que pongas el frame pacer usarán este modo.'
                }
            }
        })
    # The game page: each control applies at once, unless it is the page
    # being drawn.
    $c.GamePacerOn.Add_Click({ if (-not $script:Gui.SettingPage) { Start-JuicerGuiGameAction $(if ($script:Gui.C.GamePacerOn.IsChecked) { 'PacerOn' } else { 'PacerOff' }) } })
    $c.GameFluidez.Add_Checked({ if (-not $script:Gui.SettingPage) { Start-JuicerGuiGameAction 'Prioridad' 'Fluidez' } })
    $c.GameLatencia.Add_Checked({ if (-not $script:Gui.SettingPage) { Start-JuicerGuiGameAction 'Prioridad' 'Latencia' } })
    $c.GameRateAuto.Add_Checked({ if (-not $script:Gui.SettingPage) { Start-JuicerGuiGameAction 'Fps' 0 } })
    $c.GameRateManual.Add_Checked({ if (-not $script:Gui.SettingPage) { [void]$script:Gui.C.GameFps.Focus() } })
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
    $c.PacerEngine.Add_SelectionChanged({
            if ($script:Gui.SettingMode) { return }
            $item = $script:Gui.C.PacerEngine.SelectedItem
            if (-not $item) { return }
            Start-JuicerGuiLimiter -Engine ([string]$item.Tag)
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

# Advanced (the mode), GameIntroSeen (the first-visit explainer of the game page was dismissed)
# and Window (Left, Top, Width, Height, Maximized).
function Read-JuicerUiPrefs {
    $p = Get-JuicerUiPrefsPath
    $prefs = @{ Advanced = $false; Window = $null; GameIntroSeen = $false }
    if (Test-Path -LiteralPath $p) {
        try {
            $d = ConvertTo-JuicerHashtable ([IO.File]::ReadAllText($p) | ConvertFrom-Json)
            $prefs.Advanced = [bool]$d.Advanced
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
    [IO.File]::WriteAllText((Get-JuicerUiPrefsPath), (ConvertTo-JuicerJson $all), (New-Object Text.UTF8Encoding $false))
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
        else { return $false }
        return $true
    }
    $false
}

# The tabs only someone who wants to choose setting by setting needs. The
# simple window keeps Empezar, Equipo, Juegos and Deshacer.
$script:AdvancedTabs = @('TabAjustes', 'TabDebloat', 'TabInstalar', 'TabInicio', 'TabAjusteFino', 'TabMantenimiento', 'TabMitos')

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
            "$(if ($pending.Count -eq 1) { 'Hay 1 ajuste que conviene' } else { "Hay $($pending.Count) ajustes que convienen" }) a tu equipo sin aplicar. Antes se intenta crear un punto de restauración, y todo se puede deshacer."
        } else {
            '✓ Ya tienes aplicado todo lo que conviene a tu equipo.'
        }
        $c.BtnHomeOptimize.Content = $(if ($pending.Count -gt 0) { 'Optimizar ahora' } else { 'Todo aplicado ✓' })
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
    $c.HomeUndoNote.Text = if ($n -gt 0) { $(if ($n -eq 1) { 'Win Juicer ha hecho 1 cambio en este equipo. Puedes deshacerlo aquí o en la pestaña Deshacer.' } else { "Win Juicer ha hecho $n cambios en este equipo. Puedes deshacerlos todos, o uno a uno en la pestaña Deshacer." }) } else { 'Todavía no has cambiado nada. Todo lo que haga Win Juicer se podrá deshacer.' }
}

# «Listo para jugar»: one line per thing, a tick or a warning with its reason. What could not be
# read is not in the list, so a card with nothing to say stays hidden.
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
        if ($l.Reason) { [void]$row.Children.Add((New-JuicerUi TextBlock @{ Text = $l.Reason; Foreground = '#9A9AA5'; TextWrapping = 'Wrap'; Margin = '18,0,0,0' })) }
        [void]$c.ReadyPanel.Children.Add($row)
    }
}

# Optimizar ahora: what is recommended for this PC, without the Extreme
# level, with a restore point first, after one plain question.
function Invoke-JuicerGuiHomeOptimize {
    if (-not $script:Gui.Ready) { Show-JuicerGuiMessage 'Espera un momento: Win Juicer todavía está leyendo tu equipo.' | Out-Null; return }
    $ids = @(Get-JuicerHomeSelection @(Get-JuicerCatalog) $script:Gui.Snapshot.States $script:Gui.Advice)
    if ($ids.Count -eq 0) {
        Show-JuicerGuiMessage 'Ya tienes aplicado todo lo que conviene a tu equipo.' | Out-Null
        return
    }
    $catalog = @(Get-JuicerCatalog)
    $tweaks = @($ids | ForEach-Object { $id = $_; $catalog | Where-Object { $_.Id -eq $id } | Select-Object -First 1 })
    if (-not (Confirm-JuicerGui (Format-JuicerApplyConfirm $tweaks -SystemRestoreOff:([bool]$script:Gui.Snapshot.SystemRestoreOff)))) { return }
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
        $what = if ($Action -eq 'uninstall') { 'Se desinstalará' } else { 'Se instalará' }
        if (-not (Confirm-JuicerGui ("${what}:`n`n" + (@($names | ForEach-Object { "· $_" }) -join "`n") + "`n`n¿Seguir?"))) { return }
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
        if (Confirm-JuicerGui "El diario de cambios de Win Juicer está dañado: sin él no se pueden deshacer los ajustes ya aplicados.`n`nHay una copia del diario anterior. ¿La restauro? El diario dañado queda aparte (diario.dañado.json), sin borrarlo. Si la copia es un paso más antigua, olvidará el último cambio guardado." 'Warning') {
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
    } -Quiet
    if (-not $NoReading) {
        Start-JuicerGuiReady @{ Changes = $true }
        Start-JuicerGuiAudit -Quiet
    }
    Start-JuicerGuiTask 'Buscando versiones nuevas…' 'Update' @{} {
        param($x)
        $script:Gui.Update = $x.Update
        if ($x.Update) {
            $script:Gui.C.UpdateNote.Text = "Hay otra versión publicada ($($x.Update.Latest)); tienes la $($x.Update.Local)."
            $script:Gui.C.UpdatePanel.ToolTip = $x.Update.Command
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

# Builds the window and its controls. -NoShow returns it without opening it:
# the tests draw every tab with real controls and close it.
function Show-JuicerGui {
    param([switch]$NoShow)
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
    $reader = New-Object System.Xml.XmlNodeReader ([xml]$script:GuiXaml)
    $win = ('System.Windows.Markup.XamlReader' -as [type])::Load($reader)
    $script:Gui = @{
        # Sync: what the window and the task that is running tell each other. Closing and Cancel, the window;
        # Mutating (something is being changed right now) and the rest, the task.
        Window = $win; C = @{}; Task = $null
        Sync = [hashtable]::Synchronized(@{ Status = ''; Mutating = $false; Closing = $false; Cancel = $false; Wrote = $false; Loaded = $null; Ended = $null; CopyDone = $false; ShieldDone = $false })
        Checks = @{}; AppChecks = @{}; InstallChecks = @{}; UndoChecks = @{}
        Hw = @{ Cpu = @{}; Gpus = @() }; Advice = @{}; Snapshot = @{ States = @{}; Dns = @() }
        Installed = $null; Ready = $false; HwOk = $false; AuditRunning = $false; ChangesPending = $false; DebloatLoaded = $false; StartupLoaded = $false; GamesLoaded = $false; FineLoaded = $false; Findings = @(); Measure = @()
        Queue = (New-Object System.Collections.ArrayList); Spare = $null; NoSpare = $false; Used = (New-Object System.Collections.ArrayList)
        Opened = $false; Closing = $false; UpdateOnClose = $null
        Games = @(); ShowHidden = $false; Covers = @{}; CoverTried = @{}; CoversOfflineUntil = $null; ImageCache = @{}
        Tiles = @{}; Sections = (New-Object System.Collections.ArrayList); GalleryDirty = $false; Game = $null; Page = $null; AppCols = @()
        Off = @{}; Busy = $false; Pending = @(); PendingTimer = $null; LaterTimer = $null; RebootIds = @{}; Tips = @{}
        Shield = $null; LastError = $null; Update = $null; ReadyLines = @()
    }
    foreach ($n in (Get-JuicerGuiNames)) { $script:Gui.C[$n] = $win.FindName($n) }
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
            Start-JuicerGuiTask 'Leyendo el equipo…' 'Init' @{} { param($r) Complete-JuicerGuiInit $r } -Failed { Resolve-JuicerGuiInitFailure }
            # Once: the data folder that somebody else had made, and is not used.
            $aside = Get-JuicerHomeNotice
            if ($aside) { Show-JuicerGuiMessage $aside 'Warning' | Out-Null }
        })
    [void]$win.ShowDialog()
}
