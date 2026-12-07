require "spec"
require "../src/minknow_tui/demo"
require "../src/minknow_tui/ui"

Crysterm::Config.set "screen.headless", Crysterm::Headless::Always

private def with_ui(width, height, iterm2 = false, open_run = true, &)
  store = MinknowTui::Store.new
  demo = MinknowTui::Demo.new(store)
  window = Crysterm::Window.new(input: IO::Memory.new, output: IO::Memory.new, error: IO::Memory.new,
    width: width, height: height, default_quit_keys: false, terminfo: Unibilium.from_terminal("xterm-256color"), force_unicode: true)
  window.tput.emulator.iterm2 = true if iterm2
  interface = MinknowTui::UI.new(store, window)
  window.repaint
  if open_run
    window.press(Tput::Key::Enter)
    window.repaint
  end
  begin
    yield store, demo, interface, window
  ensure
    demo.stop
    window.destroy
  end
end

describe "minknow-tui headless UI" do
  it "keeps the selected position and run when opening the page chooser from either sidebar" do
    with_ui(120, 36) do |store, _, interface, window|
      old = store.positions["X1"].history[1]
      store.select_run(old.id)
      interface.refresh
      [interface.positions_view, interface.runs_view].each do |sidebar|
        sidebar.focus
        window.press('g')
        interface.dialog.should be_a(MinknowTui::Picker)
        store.position_id.should eq("X1")
        store.run_id.should eq(old.id)
        window.press(Tput::Key::Escape)
        window.focused.should be(sidebar)
      end
      window.press(Tput::Key::Escape)
      window.focused.should be(interface.browser)
    end
  end

  it "restores the experiment filter and each experiment's own run cursor" do
    with_ui(80, 24, open_run: false) do |store, _, interface, window|
      store.positions["X1"].history.last.experiment = "second"
      window.press('e')
      window.press('/')
      window.type("experiment-01")
      window.press(Tput::Key::Enter)
      window.press(Tput::Key::Enter)
      window.press(Tput::Key::Down)
      selected = interface.browser.selected_key
      window.press(Tput::Key::Escape)
      store.filter.should eq("experiment-01")
      window.press(Tput::Key::Escape)
      window.press(Tput::Key::End)
      window.press(Tput::Key::Enter)
      interface.browser.selected_key.should_not eq(selected)
      window.press(Tput::Key::Escape)
      window.press(Tput::Key::Home)
      window.press(Tput::Key::Enter)
      interface.browser.selected_key.should eq(selected)
    end
  end

  it "keeps a picker focused when its underlying graph becomes unavailable" do
    with_ui(80, 24) do |store, _, interface, window|
      window.press('2')
      window.press('r')
      picker = interface.dialog.as(MinknowTui::Picker)
      position = store.positions["X1"]
      position.current_acquisition = nil
      store.sync_selection
      interface.refresh
      interface.page.run_stats?.should be_true
      window.focused.should be(picker.list)
      window.press(Tput::Key::Down)
      window.press(Tput::Key::Enter)
      store.run_id.should eq(position.history[1].id)
      interface.dialog.should be_nil
    end
  end

  it "applies a run filter to the list, then opens and returns to the chosen result" do
    with_ui(80, 24, open_run: false) do |store, _, interface, window|
      window.press('e')
      window.press(Tput::Key::Enter)
      window.press('/')
      window.type("sample-2")
      window.press(Tput::Key::Enter)
      window.focused.should be(interface.browser)
      store.filter.should eq("sample-2")
      window.press('/')
      window.type("discard")
      window.press(Tput::Key::Escape)
      store.filter.should eq("sample-2")
      interface.browser.rows.skip(1).map(&.[2]).should eq(Array.new(4, "sample-2"))
      window.press(Tput::Key::Down)
      window.press('i')
      interface.dialog.as(MinknowTui::DetailsDialog).body.content.should contain("demo-X2-protocol-1")
      window.press(Tput::Key::Escape)
      window.press(Tput::Key::Enter)
      store.run_id.should eq("demo-X2-protocol-1")
      window.press(Tput::Key::Escape)
      store.filter.should eq("sample-2")
      interface.browser.selected_key.should eq({"X2", "demo-X2-protocol-1"})
      window.press(Tput::Key::Escape)
      store.filter.should be_empty
    end
  end

  it "inspects the highlighted position and follows new messages without switching runs" do
    with_ui(80, 24, open_run: false) do |store, _, interface, window|
      original = store.run_id
      window.press(Tput::Key::End)
      window.press('i')
      store.log_position_id.should eq("X4")
      body = interface.dialog.as(MinknowTui::DetailsDialog).body
      body.content.should contain("Simulated hardware communication error")
      body.content.should contain("Demo device connection lost")
      store.event("X4", "WARN", "Connection retry")
      store.event("X1", "WARN", "Unrelated warning")
      interface.refresh
      body.content.should contain("Connection retry")
      body.content.should_not contain("Unrelated warning")
      window.press(Tput::Key::Escape)
      store.log_position_id.should eq(store.position_id)
      store.run_id.should eq(original)
      interface.browser.selected_key.should eq({"X4", ""})
    end
  end

  it "shows retained position events from the selected protocol run's time range" do
    with_ui(80, 24) do |store, _, interface, _|
      old = store.positions["X1"].history[1]
      at = old.started_at || fail "Expected a start time"
      store.event("X1", "WARN", "Past warning", at)
      store.event("X1", "INFO", "Past finish", old.ended_at || fail "Expected an end time")
      store.event("X2", "WARN", "Wrong position", at)
      store.event("X1", "WARN", "Today")
      store.select_run(old.id)
      interface.refresh
      interface.events_view.label.to_s.should contain("during protocol run")
      text = interface.events_view.content
      text.should contain("Past warning")
      text.should contain("Past finish")
      text.should_not contain("Wrong position")
      text.should_not contain("Today")
      old.ended_at = nil
      interface.refresh
      interface.events_view.content.should contain("time range unavailable")
      store.select_run(store.positions["X1"].history.last.id)
      interface.refresh
      interface.events_view.content.should contain("No retained position events")
      store.follow_current_run
      interface.refresh
      interface.events_view.content.should contain("Today")
    end
  end

  [{80, 24}, {120, 36}].each do |size|
    it "opens the same Quick view from both browsers at #{size}" do
      with_ui(size[0], size[1], open_run: false) do |store, _, interface, window|
        window.dump.to_s.should contain("Sequencing Overview")
        window.dump.to_s.should contain("Hardware Error")
        window.press(Tput::Key::Enter)
        window.press('g')
        picker = interface.dialog.as(MinknowTui::Picker)
        picker.list.items.should contain("8  Temperature history")
        picker.list.current_index = picker.list.items.index!("7  Q score over time")
        window.press(Tput::Key::Enter)
        interface.page.should eq(MinknowTui::QuickPage::QOverTime)
        window.press('[')
        interface.page.should eq(MinknowTui::QuickPage::QHistogram)
        window.press(Tput::Key::Escape)
        window.repaint
        window.dump.to_s.should contain("Sequencing Overview")
        window.press('e')
        window.press(Tput::Key::Enter)
        interface.browser.view.runs?.should be_true
        window.press(Tput::Key::Down)
        window.press(Tput::Key::Enter)
        interface.page.should eq(MinknowTui::QuickPage::RunStats)
        store.run_id.should_not eq(store.position.try(&.current_run))
        window.press('g')
        interface.dialog.as(MinknowTui::Picker).list.items.should_not contain("2  Channel states")
        window.press(Tput::Key::Escape)
        window.press(Tput::Key::Escape)
        window.repaint
        window.dump.to_s.should contain("Experiments / experiment-01")
        window.press(Tput::Key::Escape)
        interface.browser.view.experiments?.should be_true
      end
    end
  end

  it "fits quick navigation, activity hints and the page chooser across terminal sizes" do
    [{80, 24}, {100, 30}, {160, 24}, {200, 60}].each do |width, height|
      with_ui(width, height) do |_, _, interface, window|
        window.press('3')
        window.repaint
        lines = window.dump.to_s.lines.select(&.starts_with?("|"))
        heading = lines.find(&.includes?("Pore activity")) || fail "Missing page heading"
        heading.should contain("g pages")
        lines.last.should contain("u unit")
        lines.last.should contain("q quit")
        if interface.positions_view.visible_in_tree?
          lines.any?(&.includes?("Hardware Error")).should be_true
          interface.positions_view.overflows_x?.should be_false
        end
        window.press('g')
        window.repaint
        chooser = interface.dialog.as(MinknowTui::Picker)
        chooser.aheight.should eq(chooser.list.items.size + 2)
        chooser.awidth.should be <= 32
        window.dump.to_s.should contain("9  Bias voltage history")
      end
    end
  end

  it "reflows the same open page one column or row at a time" do
    with_ui(80, 24) do |_, _, interface, window|
      window.press('3')
      window.unpin_width
      window.unpin_height
      previous_side = 0
      (80..161).each do |width|
        window.emit(Crysterm::Event::DeviceResize, Crysterm::Size.new(width, 24))
        interface.refresh
        window.repaint
        side = interface.compact? ? 0 : interface.positions_view.awidth
        side.should be >= previous_side
        (side - previous_side).should be <= 1 if previous_side > 0
        previous_side = side
        unless interface.compact?
          interface.positions_view.overflows_x?.should be_false
          interface.positions_view.rows.map(&.last).should contain("Hardware Error")
        end
        interface.page.pore_activity?.should be_true
      end
      previous_log = interface.events_view.aheight
      (24..60).each do |height|
        window.emit(Crysterm::Event::DeviceResize, Crysterm::Size.new(161, height))
        interface.refresh
        window.repaint
        interface.positions_view.awidth.should eq(previous_side)
        (interface.events_view.aheight - previous_log).in?(0..1).should be_true
        previous_log = interface.events_view.aheight
      end
    end
  end

  it "aligns yield fields and stacks them when the pane narrows" do
    with_ui(120, 36) do |store, demo, interface, window|
      window.press('4')
      window.repaint
      screen = window.dump.to_s
      screen.should match(/Pass yield +8\.20 Gb +Pass basecalls +1\.05 M/)
      screen.should match(/Estimated yield +9\.30 Gb +Acquired reads +1\.10 M/)
      screen.should contain("Quick view  ·  Cumulative output")

      position = store.positions["X1"]
      position.capabilities["detail.yield"] = "{bold}API issue{/bold}"
      interface.refresh
      window.repaint
      window.dump.to_s.should contain("{bold}API issue{/bold}")
      window.dump.to_s.lines.index(&.includes?("Acquisition seconds")).should eq(screen.lines.index(&.includes?("Acquisition seconds")))

      window.unpin_width
      window.unpin_height
      window.emit(Crysterm::Event::DeviceResize, Crysterm::Size.new(50, 36))
      window.repaint
      demo.update
      interface.refresh
      window.repaint
      lines = window.dump.to_s.lines
      pass_row = lines.index(&.includes?("Pass yield")) || fail "Missing pass yield"
      lines[pass_row + 1].should match(/Pass basecalls +1\.05 M/)
      lines.any?(&.includes?("Acquired reads")).should be_true
      lines.any?(&.includes?("Acquisition seconds")).should be_true
      window.press('5')
      demo.update
      interface.refresh
      window.repaint
      lines = window.dump.to_s.lines
      n50_row = lines.index(&.includes?("N50 basecalled")) || fail "Missing N50"
      lines[n50_row + 1].should match(/N50 estimated: +13\.10 kb/)
    end
  end

  it "fits Positions to a few devices and gives the remaining sidebar to run history" do
    with_ui(120, 36) do |store, _, interface, window|
      positions = interface.positions_view
      window.dump(positions.aleft, positions.aleft + positions.awidth, positions.atop, positions.atop + positions.aheight).to_s.should contain("X4")
      store.positions.reject! { |name, _| name != "X1" }
      interface.refresh
      window.repaint
      interface.positions_view.aheight.should eq(5)
      interface.runs_view.aheight.should be > interface.positions_view.aheight
      window.dump.to_s.should contain("X1")
      sidebar = interface.positions_view.parent.as(Crysterm::Widget::Splitter)
      sidebar.dividers.first.position = 7
      interface.refresh
      window.repaint
      interface.positions_view.aheight.should eq(7)
      window.unpin_width
      window.unpin_height
      window.emit(Crysterm::Event::DeviceResize, Crysterm::Size.new(140, 44))
      interface.refresh
      window.repaint
      interface.positions_view.aheight.should eq(7)
      20.times do |i|
        name = "extra-#{i}"
        store.positions[name] = MinknowTui::Position.new(name)
      end
      interface.refresh
      window.repaint
      interface.positions_view.aheight.should eq(8)
      interface.positions_view.focus
      window.press(Tput::Key::End)
      store.position_id.should eq("extra-9")
    end
  end

  [{120, 36}, {80, 24}].each do |size|
    it "keeps the overview concise and exposes full settings in Details at #{size}" do
      with_ui(size[0], size[1]) do |store, _, interface, window|
        run = store.run || fail "Expected a demo run"
        acquisition = store.acquisition_id || fail "Expected a demo acquisition"
        store.detail.barcoding_kits = "EXP-NBD114"
        store.detail.basecall_model = "dna_r10.4.1_e8.2_400bps_sup"
        store.detail.alignment_reference = "/data/reference.fa"
        store.detail.alignment_bed = "/data/targets.bed"
        interface.refresh
        window.repaint
        visible = window.dump.to_s
        visible.should match(/Sample:\s+sample-A/)
        visible.should contain("Started:")
        visible.should contain("Pass yield:")
        content = interface.overview.strip_tags(interface.overview.content).gsub(/ +/, " ")
        [run.kit, "dna_r10.4.1_e8.2_400bps_sup", "Current flow cell: ABC12340", "Pore occupancy:"].each do |value|
          content.should contain(value)
        end
        content.should_not contain(run.id)
        content.should_not contain("Alignment BED:")
        interface.overview.focus
        window.press(Tput::Key::End)
        window.repaint
        window.dump.to_s.should match(/Current flow cell:\s+ABC12340/)
        window.press('i')
        details = interface.dialog.as(MinknowTui::TextDialog).body.content
        [run.id, run.protocol, run.output, acquisition, "EXP-NBD114", "/data/reference.fa", "/data/targets.bed"].each do |value|
          details.should contain(value)
        end
      end
    end
  end

  it "preserves a long output path when the open Details dialog is resized" do
    with_ui(120, 36) do |store, _, interface, window|
      run = store.run || fail "Expected a demo run"
      run.sample = "{bold}sample{/bold}"
      run.output = "/data/" + "測定-output/" * 20
      window.press('i')
      window.repaint
      body = interface.dialog.as(MinknowTui::TextDialog).body
      window.dump.to_s.should contain(run.sample)
      wide = body.strip_tags(body.content)
      window.unpin_width
      window.unpin_height
      window.emit(Crysterm::Event::DeviceResize, Crysterm::Size.new(80, 24))
      interface.refresh
      window.repaint
      narrow = body.strip_tags(body.content)
      [wide, narrow].each do |report|
        path = report.split("Output:", 2).last.split("Acquisition", 2).first
        path.gsub(/\s+/, "").should eq(run.output)
      end
      narrow.lines.size.should be > wide.lines.size
    end
  end

  it "renders literal markup in overview values and indents wrapped sample names" do
    with_ui(120, 36) do |store, _, interface, window|
      run = store.run || fail "Expected a demo run"
      run.sample = "{red-bg}sample{/red-bg}"
      interface.refresh
      window.repaint
      window.dump.to_s.should contain(run.sample)
      run.sample = "長いサンプル名" * 12
      interface.refresh
      window.repaint
      lines = interface.overview.strip_tags(interface.overview.content).lines
      sample_row = lines.index(&.starts_with?("  Sample:")) || fail "Expected a Sample field"
      lines[sample_row + 1].should start_with(" " * 21)
      lines[sample_row + 1].should contain("長")
      lines.each do |line|
        Tput::Unicode.str_width(line, true).should be <= interface.overview.content_width
      end
    end
  end

  it "shows device types and short model names in Positions and its picker" do
    with_ui(120, 36) do |store, _, interface, window|
      {"Minion" => "MinION", "Promethion 2 Solo" => "P2 Solo", "P2 Solo" => "P2 Solo",
       "Minion Mk1c" => "Mk1C", "Gridion" => "GridION"}.each do |type, label|
        store.positions["X1"].device_type = type
        interface.refresh
        window.repaint
        view = interface.positions_view
        text = window.dump(view.aleft, view.aleft + view.awidth, view.atop, view.atop + view.aheight).to_s
        text.should contain(label)
        text.should contain("Sequencing")
        text.should contain("Hardware Error")
        window.press('p')
        interface.dialog.as(MinknowTui::Picker).list.items.join.should contain("X1  #{label}")
        window.press(Tput::Key::Escape)
      end
    end
  end

  it "keeps instrument identifiers and stream messages literal in tab summaries" do
    with_ui(80, 24) do |store, _, interface, window|
      position = store.positions["X1"]
      position.device = "{bold}機器{/bold}"
      position.error = "{red-fg}check device{/red-fg}"
      window.press('8')
      interface.refresh
      window.repaint
      text = window.dump.to_s
      text.should contain(position.device)
      text.should contain(position.error)
      text.should match(/Channels: +512/)

      window.press('2')
      position.update_channel(1, MinknowTui::ChannelState.new("pore", 1_u32))
      position.capabilities["channels"] = "{bold}status{/bold}"
      interface.refresh
      window.repaint
      before = interface.pores.info.dump.to_s
      before.should contain("{bold}status{/bold}")
      before.should contain("Well: 1")
      position.update_channel(1, MinknowTui::ChannelState.new("{bold}custom{/bold}", 1_u32))
      interface.refresh
      window.repaint
      after = interface.pores.info.dump.to_s
      after.should contain("{bold}custom{/bold}")
      after.index("Well: 1").should eq(before.index("Well: 1"))
    end
  end

  [{120, 36}, {80, 24}].each do |size|
    it "previews run history without changing selection until Enter at #{size}" do
      with_ui(size[0], size[1]) do |store, _, interface, window|
        position = store.positions["X1"]
        live, old, older = position.history
        old.output = "/data/" + "sequencing-output/" * 24 + old.sample
        start = Time.local(2026, 11, 18, 21, 8)
        old.started_at = start
        old.ended_at = start + 10.minutes
        older.started_at = start - 1.day
        older.ended_at = start - 23.hours
        unless interface.compact?
          interface.refresh
          window.repaint
          view = interface.runs_view
          text = window.dump(view.aleft, view.aleft + view.awidth, view.atop, view.atop + view.aheight).to_s
          text.lines.find(&.includes?("11/18 21:08")).to_s.should contain("Done")
          view.rows.size.should eq(position.history.size + 1)
          interface.runs_view.focus
          window.press(Tput::Key::Down)
          store.run_id.should eq(old.id)
          view.rows[2].first.should start_with("› ")
          window.press(Tput::Key::Down)
          store.run_id.should eq(older.id)
          window.press(Tput::Key::Up)
          store.run_id.should eq(old.id)
          store.follow_current_run
          interface.refresh
        end
        window.press('r')
        picker = interface.dialog.as(MinknowTui::Picker)
        window.repaint
        window.press(Tput::Key::Down)
        preview = picker.preview || fail "Expected a history preview"
        [old.id, old.output, old.kit, old.experiment, "00:10:00", "Acquisitions: 2"].each { |value| preview.content.should contain(value) }
        store.run_id.should eq(live.id)
        window.press(Tput::Key::Tab)
        window.focused.should eq(preview)
        window.press(Tput::Key::End)
        preview.child_base.should be > 0
        window.press(Tput::Key::Escape)
        store.run_id.should eq(live.id)
        window.press('r')
        window.repaint
        window.press(Tput::Key::Down)
        window.press(Tput::Key::Tab)
        window.press(Tput::Key::Enter)
        store.run_id.should eq(old.id)
      end
    end
  end

  it "opens the selected live pore trace and restores the pore grid on Escape" do
    with_ui(80, 24) do |store, demo, interface, window|
      window.press('2')
      window.press(Tput::Key::Left)
      window.press('t')
      trace = store.trace || fail "Expected a trace for the selected channel"
      trace.channel.should eq(2)
      dialog = interface.dialog.as(MinknowTui::SignalDialog)
      dialog.info.content.should contain("Waiting")
      demo.update
      interface.refresh
      window.repaint
      dialog.chart.series.first.points.size.should eq(MinknowTui::SignalTrace::LIMIT)
      window.dump.to_s.should contain("Time within trace (ms)")
      window.press(Tput::Key::Escape)
      trace.scope.active?.should be_false
      store.trace.should be_nil
      interface.pores.selected_channel.should eq(2)
      window.focused.should eq(interface.pores.grid)
      store.select_position("X2")
      interface.refresh
      window.press('t')
      interface.dialog.should be_nil
    end
  end

  it "keeps physical wells in place and colors only the well that reported the state" do
    with_ui(120, 36) do |store, _, interface, window|
      position = store.positions["X1"]
      position.update_channel(33, MinknowTui::ChannelState.new("pore", 3_u32))
      window.press('2')
      window.press(Tput::Key::Home)
      interface.pores.selected_channel.should eq(33)
      window.press('v')
      window.repaint
      grid = interface.pores.grid
      row = grid.atop
      x = grid.aleft + 5
      interface.pores.info.strip_tags(interface.pores.info.content).should match(/Physical wells +Map well: 3/)
      window.cell_rows[row][x].char.should eq('P')
      window.cell_rows[row][x + 3].char.should eq('·')

      position.update_channel(33, MinknowTui::ChannelState.new("strand", 2_u32))
      interface.refresh
      window.repaint
      interface.pores.selected_channel.should eq(33)
      interface.pores.info.strip_tags(interface.pores.info.content).should match(/Physical wells +Map well: 2/)
      window.cell_rows[row][x].char.should eq('·')
      window.cell_rows[row][x + 3].char.should eq('S')
      window.cell_rows[row][x + 32].char.should eq(' ')

      window.click(x + 2, row)
      interface.pores.info.strip_tags(interface.pores.info.content).should match(/Physical wells +Map well: 1/)
      window.click(x + 32, row)
      interface.pores.info.strip_tags(interface.pores.info.content).should match(/Physical wells +Map well: 1/)
      position.update_channel(33, MinknowTui::ChannelState.new("unavailable", 0_u32))
      interface.refresh
      window.repaint
      (0...4).each { |i| window.cell_rows[row][x + i].char.should eq('·') }
      window.press('v')
      interface.pores.selected_channel.should eq(33)
      interface.pores.info.content.should contain("Physical channels")
    end
  end

  it "keeps run states visible beside long sample names in the sidebar" do
    with_ui(120, 36) do |store, _, interface, window|
      view = interface.runs_view
      window.dump(view.aleft, view.aleft + view.awidth, view.atop, view.atop + view.aheight).to_s.should contain(store.run.try(&.label) || "sample")
      runs = store.positions["X1"].history
      runs.each(&.sample=("長いサンプル名" * 10))
      runs[0].state = "Running"
      runs[1].state = "Finished With Error"
      runs[2].sample = ""
      runs[2].state = "Stopped By User"
      interface.refresh
      window.repaint
      text = window.dump(view.aleft, view.aleft + view.awidth, view.atop, view.atop + view.aheight).to_s
      text.should contain("Running")
      text.should contain("Error")
      text.should contain("User stop")
      text.should contain("(no sample)")
      text.should contain("…")
      window.unpin_width
      window.unpin_height
      window.emit(Crysterm::Event::DeviceResize, Crysterm::Size.new(140, 44))
      interface.refresh
      window.repaint
      window.dump(view.aleft, view.aleft + view.awidth, view.atop, view.atop + view.aheight).to_s.should contain("User stop")
    end
  end

  it "draws a lone Q-score sample as a marker without inventing more samples" do
    with_ui(120, 36) do |store, _, interface, window|
      store.detail.qscore_medians.replace([{0.0, 10.31}])
      window.press('7')
      interface.refresh
      window.repaint
      chart = interface.qscore_chart
      chart.series.first.kind.scatter?.should be_true
      chart.series.first.points.should eq([{0.0, 10.31}])
      plot = chart.plot
      plotted = (plot.atop...plot.atop + plot.aheight).any? do |y|
        (plot.aleft...plot.aleft + plot.awidth).any? do |x|
          cell = window.cell_rows[y][x]
          rgb = Crysterm::Attr.unpack_color(Crysterm::Attr.fg(cell.attr))
          red, green, blue = (rgb >> 16) & 255, (rgb >> 8) & 255, rgb & 255
          cell.char != ' ' && green > blue && green > red + 20
        end
      end
      plotted.should be_true
      window.dump.to_s.should contain("Latest median Q: 10.31")
      store.detail.qscore_medians.put(3600, 11.0)
      interface.refresh
      chart.series.first.kind.line?.should be_true
    end
  end

  it "shows the position API as available through activity and preserves authentication errors after disconnection" do
    with_ui(120, 36) do |store, _, interface, window|
      position = store.positions["X1"]
      position.capabilities["flow_cell"] = "Unsupported"
      position.capabilities["activity"] = "Available"
      position.connected = true
      interface.refresh
      window.press('i')
      body = interface.dialog.as(MinknowTui::TextDialog).body
      details = body.strip_tags(body.content)
      details.should match(/Position API:\s+Available/)
      details.should match(/flow_cell:\s+Unsupported/)
      window.press(Tput::Key::Escape)

      position.connected = false
      position.capabilities["flow_cell"] = "Authentication required"
      position.capabilities["activity"] = "Authentication required"
      interface.refresh
      interface.overview.strip_tags(interface.overview.content).should match(/Position API:\s+Authentication required/)
    end
  end

  it "cancels pickers without changing selection, including empty pickers" do
    with_ui(120, 36) do |store, _, interface, window|
      selected = {store.position_id, store.run_id, store.acquisition_id, store.generation}
      ['p', 'r', 'a'].each do |key|
        window.press(key)
        interface.dialog.should_not be_nil
        window.press(Tput::Key::Down) if key == 'r'
        window.press(Tput::Key::Escape)
        interface.dialog.should be_nil
        {store.position_id, store.run_id, store.acquisition_id, store.generation}.should eq(selected)
      end
      store.select_position(nil)
      interface.refresh
      ['r', 'a'].each do |key|
        window.press(key)
        window.press(Tput::Key::Escape)
        interface.dialog.should be_nil
        store.position_id.should be_nil
      end
    end
  end

  it "moves list selection with vi keys, changes focus, and filters using text input" do
    with_ui(120, 36) do |store, _, interface, window|
      interface.positions_view.focus
      window.press('j')
      store.position_id.should eq("X2")
      before = window.focused
      window.press(Tput::Key::Tab)
      window.focused.should_not be(before)
      window.press('/')
      window.type("X4")
      window.press(Tput::Key::Enter)
      store.filter.should eq("X4")
      interface.positions_view.rows.size.should eq(3)
      window.press(Tput::Key::Escape)
      store.filter.should eq("")
    end
  end

  it "keeps the event viewport stable while scrolled up and resumes at End" do
    with_ui(120, 36) do |store, _, interface, window|
      80.times { |i| store.event("X1", "INFO", "Message #{i}") }
      interface.refresh
      window.repaint
      interface.events_view.focus
      window.press(Tput::Key::Home)
      window.repaint
      before = interface.events_view.child_base
      store.event("X1", "INFO", "New message")
      interface.refresh
      window.repaint
      interface.events_view.child_base.should eq(before)
      window.press(Tput::Key::End)
      interface.events_view.child_base.should be > before
    end
  end

  it "folds the sidebars on resize and moves focus out of hidden panes" do
    with_ui(120, 36) do |_, _, interface, window|
      interface.runs_view.focus
      window.unpin_width
      window.unpin_height
      window.emit(Crysterm::Event::DeviceResize, Crysterm::Size.new(80, 24))
      interface.refresh
      window.repaint
      interface.compact?.should be_true
      window.focused.should_not be(interface.runs_view)
      window.dump.to_s.should contain("q quit")
    end
  end

  it "keeps keyboard focus on the event log when a resize hides the sidebar" do
    with_ui(120, 36) do |_, _, interface, window|
      interface.events_view.focus
      window.unpin_width
      window.unpin_height
      window.emit(Crysterm::Event::DeviceResize, Crysterm::Size.new(80, 24))
      interface.compact?.should be_true
      window.focused.should be(interface.events_view)
    end
  end

  it "reserves pore legend entries in the acquisition's global order" do
    with_ui(80, 24) do |store, _, interface, window|
      position = store.positions["X1"]
      position.clear_pore_snapshot
      position.state_styles = {
        "strand" => MinknowTui::StateStyle.new("Sequencing", "", "", 3_u32),
        "custom" => MinknowTui::StateStyle.new("Custom", "", "", 1_u32),
        "pore"   => MinknowTui::StateStyle.new("Pore available", "", "", 2_u32),
      }
      window.press('2')
      interface.refresh
      window.repaint
      interface.pores.legend.dump.to_s.should contain("? Custom:   0  P Pore available:   0  S Sequencing:   0")
    end
  end

  [{120, 36}, {80, 24}].each do |size|
    it "distinguishes same-sample history, live pores and following at #{size}" do
      with_ui(size[0], size[1]) do |store, _, interface, window|
        position = store.positions["X1"]
        live, old, older = position.history
        live.sample = old.sample = "tui-playback"
        live.started_at = Time.local(2026, 11, 18, 21, 34)
        start = Time.local(2026, 11, 18, 21, 8)
        old.started_at = start
        old.ended_at = start + 10.minutes
        old.state = "Finished With Error"
        older.started_at = start - 1.hour
        interface.refresh
        window.repaint
        unless interface.compact?
          sidebar = interface.runs_view
          text = window.dump(sidebar.aleft, sidebar.aleft + sidebar.awidth, sidebar.atop, sidebar.atop + sidebar.aheight).to_s
          text.should contain("11/18 21:08")
          text.should contain("tui-playback")
        end
        window.press('r')
        window.press(Tput::Key::Down)
        window.press(Tput::Key::Enter)
        store.run_id.should eq(old.id)
        store.detail.reads = 622_i64
        interface.refresh
        window.repaint
        window.dump.to_s.should contain("HISTORY X1  ·  11/18 21:08")
        interface.overview.content.should contain("622")
        interface.overview.strip_tags(interface.overview.content).should match(/Run elapsed:\s+00:10:00/)
        old.ended_at = nil
        interface.refresh
        interface.overview.strip_tags(interface.overview.content).should match(/Run elapsed:\s+—/)
        interface.overview.content.should_not contain(old.id)
        window.press('i')
        details = interface.dialog.as(MinknowTui::TextDialog).body
        details.content.should contain(old.id)
        details.content.should contain(old.acquisitions.last)
        window.press(Tput::Key::End)
        window.repaint
        details.child_base.should be > 0
        window.press(Tput::Key::Escape)
        ['4', '5', '8', '3'].each do |key|
          window.press(key)
          window.repaint
          window.dump.to_s.should contain("HISTORY X1  ·  11/18 21:08")
        end
        window.press('2')
        interface.page.channel_states?.should be_false
        store.run_id.should eq(old.id)
        window.press('1')
        window.press('r')
        interface.dialog.as(MinknowTui::Picker).list.current_index.should eq(1)
        window.press(Tput::Key::Home)
        window.press(Tput::Key::Enter)
        interface.panels.current_index.should eq(0)
        store.run_id.should eq(live.id)
        store.acquisition_id.should eq(position.current_acquisition)
        window.repaint
        window.dump.to_s.should contain("LIVE X1  ·  11/18 21:34")
      end
    end

    it "keeps pore legend entries in place across live updates at #{size}" do
      with_ui(size[0], size[1]) do |store, _, interface, window|
        position = store.positions["X1"]
        position.channels = 3000_u32
        position.pore_layout = nil
        position.clear_pore_snapshot
        position.state_styles.clear
        window.press('2')
        interface.refresh
        window.repaint
        legend = interface.pores.legend
        (legend.atop + legend.aheight).should be <= (interface.panels.atop + interface.panels.aheight)
        initial = legend.dump.to_s
        initial.should contain("S strand:    0  A adapter:    0  P pore:    0")

        position.update_channel(1001, MinknowTui::ChannelState.new("rare"))
        position.update_channel(1002, MinknowTui::ChannelState.new("pore"))
        position.update_channel(1003, MinknowTui::ChannelState.new("pending_manual_reset"))
        (1..1000).each { |channel| position.update_channel(channel, MinknowTui::ChannelState.new("strand")) }
        interface.refresh
        window.repaint
        before = legend.dump.to_s
        before.index("S strand: 1000  A adapter:    0  P pore:    1").should eq(initial.index("S strand:"))
        legend.strip_tags(legend.content).should end_with("? rare:    1")

        (2..1001).each { |channel| position.update_channel(channel, MinknowTui::ChannelState.new("pore")) }
        position.update_channel(1004, MinknowTui::ChannelState.new("adapter"))
        interface.refresh
        window.repaint
        after = legend.dump.to_s
        after.index("S strand:    1  A adapter:    1  P pore: 1001").should eq(initial.index("S strand:"))
        legend.strip_tags(legend.content).should end_with("? rare:    0")

        position.update_channel(1004, MinknowTui::ChannelState.new("rare"))
        interface.refresh
        window.repaint
        legend.dump.to_s.gsub(/\d/, " ").should eq(after.gsub(/\d/, " "))
      end
    end

    it "renders pore backgrounds with contrasting letters and isolated selection at #{size}" do
      with_ui(size[0], size[1]) do |store, _, interface, window|
        position = store.positions["X1"]
        position.channels = 12_u32
        position.pore_layout = nil
        position.clear_pore_snapshot
        position.state_styles.clear
        samples = [
          {"strand", 'S', "123456", 0x123456, 0xffffff},
          {"pore", 'P', "#f5f5f5", 0xf5f5f5, 0x000000},
          {"custom", '?', "808080", 0x808080, 0x000000},
          {"unblocking", 'U', "bad{tag}", 0xa53f97, 0xffffff},
          {"no_pore", '-', "", 0x90c6e7, 0x000000},
          {"saturated", '!', "", 0x68767e, 0xffffff},
          {"adapter", 'A', "", 0xede797, 0x000000},
          {"unavailable", '!', "", 0x54b8b1, 0x000000},
          {"multiple", 'M', "", 0xf57e20, 0x000000},
        ]
        samples.each_with_index do |(name, _, colour, _, _), index|
          position.update_channel(index + 1, MinknowTui::ChannelState.new(name))
          position.state_styles[name] = MinknowTui::StateStyle.new(name, colour, "", 0_u32)
        end
        window.press('2')
        interface.refresh
        window.repaint
        grid = interface.pores.grid
        samples.each_with_index do |(_, glyph, _, background, foreground), index|
          cell = window.cell_rows[grid.atop][grid.aleft + 5 + index + index // 8]
          cell.char.should eq(glyph)
          Crysterm::Attr.unpack_color(Crysterm::Attr.bg(cell.attr)).should eq(background)
          Crysterm::Attr.unpack_color(Crysterm::Attr.fg(cell.attr)).should eq(foreground)
          (Crysterm::Attr.flags(cell.attr) & Crysterm::Attr::UNDERLINE != 0).should eq(index == 0)
        end
        # The group separator and missing channels must not inherit a state background.
        row = window.cell_rows[grid.atop]
        row[grid.aleft + 13].char.should eq(' ')
        row[grid.aleft + 15].char.should eq('.')
        Crysterm::Attr.bg(row[grid.aleft + 13].attr).should eq(Crysterm::Attr.bg(row[grid.aleft + 15].attr))
        window.click(grid.aleft + 13, grid.atop) # Numbered group separator.
        interface.pores.selected_channel.should eq(1)
        window.click(grid.aleft + 14, grid.atop)
        interface.pores.selected_channel.should eq(9)
        window.click(grid.aleft + 18, grid.atop) # Beyond the partial row.
        interface.pores.selected_channel.should eq(9)
        window.press(Tput::Key::Home)
        window.press(Tput::Key::Right)
        window.repaint
        (Crysterm::Attr.flags(row[grid.aleft + 5].attr) & Crysterm::Attr::UNDERLINE).should eq(0)
        (Crysterm::Attr.flags(row[grid.aleft + 6].attr) & Crysterm::Attr::UNDERLINE).should_not eq(0)

        # Metadata can arrive after channel states; both grid and legend must repaint.
        position.state_styles["strand"] = MinknowTui::StateStyle.new("Sequencing", "ffffff", "", 0_u32)
        interface.refresh
        window.repaint
        cell = window.cell_rows[grid.atop][grid.aleft + 5]
        Crysterm::Attr.unpack_color(Crysterm::Attr.bg(cell.attr)).should eq(0xffffff)
        Crysterm::Attr.unpack_color(Crysterm::Attr.fg(cell.attr)).should eq(0x000000)
        legend = interface.pores.legend
        cell = window.cell_rows[legend.atop + 1][legend.aleft]
        cell.char.should eq('S')
        Crysterm::Attr.unpack_color(Crysterm::Attr.bg(cell.attr)).should eq(0xffffff)
        Crysterm::Attr.unpack_color(Crysterm::Attr.fg(cell.attr)).should eq(0x000000)
      end
    end

    it "navigates live channels and a 3000-channel device at #{size}" do
      with_ui(size[0], size[1]) do |store, demo, interface, window|
        window.press('2')
        demo.update
        interface.refresh
        window.repaint
        window.dump.to_s.should contain("LIVE X1")
        window.dump.to_s.should contain("Channel: 1/512")
        window.dump.to_s.should contain("Physical channels")
        window.press(Tput::Key::Left)
        interface.pores.selected_channel.should eq(2)
        window.press('l')
        interface.pores.selected_channel.should eq(1)
        window.press(Tput::Key::Down)
        interface.pores.selected_channel.should eq(9)
        window.press(Tput::Key::Home)
        interface.pores.selected_channel.should eq(33)
        8.times { window.press(Tput::Key::Right) }
        interface.pores.selected_channel.should eq(8)
        window.press(Tput::Key::End)
        interface.pores.selected_channel.should eq(89)
        store.select_run("demo-X1-protocol-1")
        demo.update
        interface.refresh
        window.repaint
        window.press('i')
        interface.dialog.as(MinknowTui::TextDialog).body.content.should contain("demo-X1-protocol-1-sequencing")
        window.press(Tput::Key::Escape)
        other = store.positions["X2"]
        other.current_run = other.history.first.id
        other.current_acquisition = other.history.first.acquisitions.last
        store.select_position("X2")
        window.press('2')
        demo.update
        interface.refresh
        window.repaint
        window.press(Tput::Key::End)
        interface.pores.selected_channel.should eq(3000)
        grid = interface.pores.grid
        grid.child_base.should be > 0
        grid.child_base_x.should be > 0
        window.repaint
        window.click(grid.aleft + 5 + 124 - grid.child_base_x, grid.atop + 24 - grid.child_base)
        interface.pores.selected_channel.should eq(2999)
        window.press(Tput::Key::Home)
        interface.pores.selected_channel.should eq(1)
        window.press('5')
        interface.panels.current_index.should eq(2)
        interface.refresh
        window.repaint
        interface.pores.visible?.should be_false
        window.dump.to_s.should contain("LIVE X2")
        window.dump.to_s.should contain("Read length")
        window.press('i')
        body = interface.dialog.as(MinknowTui::TextDialog).body
        body.strip_tags(body.content).should match(/Kit:\s+SQK-LSK114/)
        window.press(Tput::Key::Escape)
      end
    end

    it "switches iTerm2 tabs immediately without image layers at #{size}" do
      backend = Crysterm::Config.media_backend
      Crysterm::Config.set "media.backend", Crysterm::Widget::Media::Backend::Auto
      with_ui(size[0], size[1], iterm2: true) do |store, demo, interface, window|
        output = window.output.as(IO::Memory)
        [1, 2, 3, 0, 3, 1, 0].each do |tab|
          output.clear
          window.press(['1', '4', '5', '8'][tab])
          store.tab.should eq(tab)
          output.to_s.should contain("\e[2J")
          demo.update
          interface.refresh
          window.repaint
          emitted = output.to_s
          emitted.should_not contain("\e]1337;File=")
          emitted.should_not contain("\eP")
          emitted.should_not contain("\e_G")
          emitted.should match(/[\x{2801}-\x{28ff}]/) if tab == 1 || tab == 3
        end
      end
    ensure
      Crysterm::Config.set "media.backend", backend if backend
    end

    it "clears terminal graphics when switching between Host and a position at #{size}" do
      with_ui(size[0], size[1]) do |store, demo, interface, window|
        output = window.output.as(IO::Memory)
        ['1', '4', '5', '8'].each do |tab|
          window.press(tab)
          [nil, "X1"].each do |position|
            output.clear
            store.select_position(position)
            demo.update
            interface.refresh
            window.repaint
            output.to_s.should contain("\e[2J")
            interface.overview.content.includes?("Host overview").should eq(position.nil?)
            window.dump.to_s.should contain("TUI: Demo mode:")

            output.clear
            interface.refresh
            window.repaint
            output.to_s.should_not contain("\e[2J")
          end
        end
      end
    end

    it "renders and navigates positions, runs, acquisitions and statistics at #{size}" do
      with_ui(size[0], size[1]) do |store, demo, interface, window|
        interface.compact?.should eq(!interface.positions_view.visible_in_tree?)
        window.dump.to_s.should contain("LIVE X1")
        window.dump.to_s.should contain("Pass yield:")
        window.press('4')
        window.repaint
        if size[1] <= 24
          window.dump.to_s.should contain("■ Pass yield")
          window.dump.to_s.should_not contain("Yield (bases)")
        end
        window.press('5')
        demo.update
        interface.refresh
        window.repaint
        store.tab.should eq(2)
        window.dump.to_s.should contain("Read length")
        window.dump.to_s.should match(/N50 basecalled: +12\.40 kb +N50 estimated: +13\.10 kb/)
        window.press('h')
        window.repaint
        window.dump.to_s.should contain("Full range")
        window.press('h')
        window.repaint
        window.dump.to_s.should contain("Trim 1% each end")
        window.press(']')
        interface.page.should eq(MinknowTui::QuickPage::QHistogram)
        store.tab.should eq(2)
        window.repaint
        window.dump.to_s.should contain("Q score histogram")
        window.press(']')
        window.repaint
        window.dump.to_s.should contain("Q score over time")
        window.press('9')
        window.repaint
        window.dump.to_s.should match(/Bias voltage: +-?[\d.]+ mV/)
        window.press('3')
        window.repaint
        window.dump.to_s.should contain("Pore activity")
        window.dump.to_s.should match(/Elapsed: +0–120 min +Bucket width: +5 min/)
        window.dump.to_s.should match(/Unit: +Channel time \(%\)/)
        chart = interface.activity_chart
        chart.values.size.should eq(chart.content_width)
        chart.values.first.should eq(chart.values[1])
        chart.values.last.sum.should be_close(100.0, 0.001)
        window.press('d')
        window.repaint
        window.dump.to_s.should contain("Detailed")
        window.press('u')
        window.repaint
        window.dump.to_s.should contain("State samples")
        window.press('a')
        window.repaint
        interface.dialog.should_not be_nil
        window.press(Tput::Key::Up)
        window.press(Tput::Key::Enter)
        interface.dialog.should be_nil
        store.acquisition_id.should eq("demo-X1-protocol-0-calibration")
        window.press('p')
        window.repaint
        window.press(Tput::Key::Home)
        window.press(Tput::Key::Enter)
        store.position_id.should be_nil
        interface.refresh
        window.repaint
        interface.overview.content.should contain("Host overview")
        window.press('?')
        interface.dialog.should_not be_nil
        window.press(Tput::Key::Escape)
        interface.dialog.should be_nil
      end
    end
  end

  it "returns to read length when basecalling is off and shows only applicable graph keys" do
    with_ui(80, 24) do |store, _, interface, window|
      window.dump.to_s.should_not contain("v graph")
      window.press('6')
      interface.page.should eq(MinknowTui::QuickPage::QHistogram)
      store.detail.basecalling_enabled = false
      interface.refresh
      window.press('6')
      window.repaint
      interface.page.should eq(MinknowTui::QuickPage::ReadLength)
      text = window.dump.to_s
      text.should contain("Basecalling off")
      text.should contain("h range")
      text.should_not contain("v graph")
      text.should_not contain("1/3")
      window.press('8')
      window.repaint
      window.dump.to_s.should contain("Temperature history")
    end
  end

  it "filters without changing selected identity and handles an empty manager" do
    with_ui(120, 36) do |store, _, interface, window|
      store.filter = "X4"
      interface.refresh
      interface.positions_view.rows.size.should eq(3)
      store.position_id.should eq("X1")
      store.select_position(nil)
      store.positions.clear
      interface.refresh
      window.repaint
      interface.overview.strip_tags(interface.overview.content).should match(/Positions:\s+0/)
    end
  end
end
