require "crysterm"
require "./model"
require "./run_browser"
require "./theme"
require "./tab_fields"
require "./pore_map"
require "./signal_dialog"

module MinknowTui
  alias CT = Crysterm
  alias CW = Crysterm::Widgets

  class Picker < CT::Widget::Dialog
    class ChoiceList < CW::List
      # Let the dialog accelerator handle Escape after the window shortcuts.
      def handle_key_press(event)
        return if event.key == Tput::Key::Escape
        super
      end

      # Crysterm's default cancellation also activates the highlighted item.
      def cancel_current : Nil
        parent.as(Picker).reject
      end
    end

    getter! list : CW::List
    getter preview : CW::ScrollableText? = nil
    @preview_rows = 0

    def initialize(window : CT::Window, title : String, items : Array(String), initial = 0, previews : Array(String)? = nil, &selected : Int32 ->)
      super(parent: window, width: "90%", height: "75%", keys: true, parse_tags: false, layout: CT::Layout::Dock.new)
      self.label = title
      lines = previews.try(&.flat_map(&.lines)) || [] of String
      longest = (items + lines + [title]).max_of { |line| Tput::Unicode.str_width(line, window.full_unicode?) }
      self.max_width = longest + 6
      if previews
        @preview_rows = Math.max(1, previews.max_of?(&.lines.size) || 0)
        self.max_height = items.size + @preview_rows + 3
        preview = CW::ScrollableText.new(parent: self, layout_hint: :bottom,
          keys: true, vi_keys: true, parse_tags: false, content: previews[initial]? || "")
        @preview = preview
        CW::Box.new(parent: self, height: 1, layout_hint: :bottom, parse_tags: false,
          content: "─ Run details · Tab to scroll ─", style: CT::Style.new(fg: Theme::MUTED))
      else
        self.max_height = Math.max(1, items.size) + 2
      end
      @list = ChoiceList.new(parent: self, width: "100%", height: "100%", layout_hint: :center, items: items, keys: true, vi_keys: true, parse_tags: false)
      list.current_index = initial unless items.empty?
      if previews && preview
        list.on(CT::Event::ItemSelected) do |event|
          preview.content = previews[event.index]? || ""
          preview.scroll_to(0)
        end
        on(CT::Event::KeyPress) do |event|
          if event.key == Tput::Key::Tab || event.key == Tput::Key::ShiftTab
            window.focused == list ? preview.focus : list.focus
            event.accept
          end
        end
      end
      list.on(CT::Event::ItemActivated) do |event|
        selected.call(event.index)
        accept
      end
    end

    def fit_preview
      return unless preview = @preview
      rows = Math.max(2, aheight - ivertical - 1) # divider between the list and details
      reserved = Math.min(Math.max(1, list.items.size), rows // 2)
      height = Math.min(@preview_rows, rows - reserved)
      preview.height = height unless preview.height == height
    end

    def open : Nil
      super
      fit_preview
      list.focus
    end

    protected def dialog_enter_gesture : Nil
      list.activate_current
    end
  end

  class TextDialog < CT::Widget::Dialog
    getter! body : CW::ScrollableText

    def initialize(window : CT::Window, title : String, text : String, *, parse_tags = false)
      super(parent: window, width: "90%", height: "85%", parse_tags: false)
      self.label = "#{title} — Esc to close"
      @body = CW::ScrollableText.new(parent: self, width: "100%", height: "100%", keys: true, vi_keys: true, parse_tags: parse_tags,
        content: text)
    end

    def open : Nil
      super
      body.focus
    end
  end

  module FieldLayout
    # Escape values before enabling markup, including sample names and API errors.
    # Keep wrapped values aligned with their first line.
    def self.write(io : IO, label : String, value : String, color : String, width : Int32, full_unicode : Bool, label_width = 19)
      value_width = Math.max(1, width - label_width - 3)
      prefix = "  {#{Theme::MUTED}-fg}#{CT::Widget.escape_tags((label + ":").ljust(label_width))}{/#{Theme::MUTED}-fg}"
      if Tput::Unicode.str_width(label, full_unicode) + 2 > label_width
        io << prefix << '\n'
        prefix = " " * (label_width + 2)
      end
      value.split('\n').each do |line|
        loop do
          bytes = Tput::Unicode.leading_byte_len(line, value_width, full_unicode)
          part = line.byte_slice(0, bytes)
          io << prefix << "{#{color}-fg}" << CT::Widget.escape_tags(part) << "{/#{color}-fg}\n"
          prefix = " " * (label_width + 2)
          break if bytes >= line.bytesize || bytes == 0
          line = line.byte_slice(bytes)
        end
      end
    end
  end

  class DetailsDialog < TextDialog
    @rows = [] of Tuple(String, String?, String)
    @rendered_width : Int32?
    property live_fields : Proc(DetailsDialog, Nil)?

    def initialize(window : CT::Window, title : String)
      super(window, title, "", parse_tags: true)
    end

    def section(title : String)
      @rows << {title, nil, Theme::TEXT}
    end

    def field(label : String, value : String, color = Theme::TEXT)
      @rows << {label, value, color}
    end

    def refresh
      width = body.content_width
      if populate = @live_fields
        @rows.clear
        populate.call(self)
      elsif width == @rendered_width
        return
      end
      text = String.build do |io|
        @rows.each_with_index do |(label, value, color), index|
          if value
            FieldLayout.write(io, label, value, color, width, body.full_unicode?, label_width: 22)
          else
            io << '\n' unless index.zero?
            io << "  {bold}" << CT::Widget.escape_tags(label) << "{/bold}\n"
          end
        end
      end.rstrip
      body.content = text unless body.content == text
      @rendered_width = width
    end

    def open : Nil
      super
      refresh
    end
  end

  class HelpDialog < TextDialog
    def initialize(window : CT::Window)
      super(window, "Help", "minknow-tui — read-only MinKNOW monitor\n\n" +
                            "Tab / Shift-Tab  Move focus\nj / k, arrows     Move selection / scroll\n" +
                            "o / e             Sequencing Overview / Experiments\n" +
                            "Enter / Esc       Open selection / back\n" +
                            "[ / ] / g         Previous page / next page / choose page by name\n" +
                            "1–9               Jump to a Quick view page\n" +
                            "h (Read length)   Trim 1% each end / full read-length range\n" +
                            "d / u             Pore activity detail / units\n" +
                            "Arrows / hjkl     Select channel in Channel states (Home/End, PgUp/PgDn)\n" +
                            "v (Channel states) Switch between physical channels and wells\n" +
                            "t (Channel states) View current from the selected live channel\n" +
                            "p                 Select position (also in compact mode)\n" +
                            "r                 Follow the current run or select history\n" +
                            "a                 Select acquisition within the protocol\n" +
                            "i                 Inspect IDs, run settings and API status\n" +
                            "/                 Filter the current list\n" +
                            "Esc               Clear filter / close dialog\n" +
                            "?                 This help\nq / Ctrl-Q        Quit\n\n" +
                            "History is limited to runs available from the MinKNOW API.\n" +
                            "Statistics are for the selected acquisition, not the entire protocol.\n" +
                            "Estimated bases and basecalled bases are shown separately.\n" +
                            "Basecall counts can differ from the number of acquired reads.\n" +
                            "Pore occupancy and channel time fractions are not live pore counts.\n" +
                            "Scroll up in Events to pause following; End resumes following.\n" +
                            "Details include API availability and connection/authentication errors.\n" +
                            "Idle streams need not send messages; their silence is normal.")
    end
  end

  enum QuickPage
    RunStats
    ChannelStates
    PoreActivity
    CumulativeOutput
    ReadLength
    QHistogram
    QOverTime
    Temperature
    BiasVoltage

    def title
      {"Run stats", "Channel states", "Pore activity", "Cumulative output", "Read length histogram",
       "Q score histogram", "Q score over time", "Temperature history", "Bias voltage history"}[value]
    end

    # Renderers and API subscriptions shared by related graphs.
    def panel
      case self
      in .run_stats?                                 then 0
      in .cumulative_output?                         then 1
      in .read_length?, .q_histogram?, .q_over_time? then 2
      in .temperature?, .bias_voltage?               then 3
      in .channel_states?                            then 4
      in .pore_activity?                             then 5
      end
    end
  end

  class UI
    private class SidebarTable < CW::ListTable
      def handle_key_press(event)
        # Escape and g belong to Quick view, rather than the table's
        # cancel/activate and jump-to-first-row bindings.
        return if event.key == Tput::Key::Escape || event.char == 'g'
        super
      end
    end

    getter window : CT::Window
    getter positions_view : CW::ListTable
    getter runs_view : CW::ListTable
    getter panels : CW::StackedWidget
    @screens : CW::StackedWidget
    getter browser : RunBrowser
    @page_heading : CW::Box
    getter page = QuickPage::RunStats
    getter events_view : CW::Log
    getter? compact = false
    getter dialog : CT::Widget::Dialog? = nil
    getter overview : CW::ScrollableText
    getter pores : PoreMap
    getter? full_histogram = false
    @header : CW::Box
    @footer : CW::Box
    @outer : CW::Splitter
    @body : CW::Splitter
    @sidebar : CW::Splitter
    @yield_text : CW::ScrollableText
    @quality_text : CW::ScrollableText
    @device_text : CW::ScrollableText
    @yield_chart : CW::GraphLineChart
    @temperature_chart : CW::GraphLineChart
    @bias_chart : CW::GraphLineChart
    getter qscore_chart : CW::GraphLineChart
    @histogram : CW::GraphBar
    @qscore_histogram : CW::GraphBar
    @activity_text : CW::ScrollableText
    @activity_axis : CW::Box
    getter activity_chart : CW::GraphStackedBar

    @activity_detailed = false
    @activity_percent = true
    @position_keys = [] of String?
    @run_keys = [] of String
    @event_keys = [] of String
    @empty_log_message = ""
    @browser_filter = ""
    @refreshing = false
    @last_chart_signature = ""
    @last_activity_signature : UInt64? = nil
    @last_view : Tuple(UInt64, Int32, QuickPage)?
    @position_row_count : Int32? = nil

    def initialize(@store : Store, window : CT::Window? = nil)
      @window = window || CT::Window.new(title: "minknow-tui", default_quit_keys: false,
        terminfo: ENV["TERM"]? == "dumb" ? Unibilium.from_terminal("xterm-256color") : true)
      @window.stylesheet = Theme::STYLESHEET
      frame = CW::Box.new(parent: @window, width: "100%", height: "100%", layout: CT::Layout::Dock.new)
      @header = CW::Box.new(parent: frame, height: 1, layout_hint: :top, parse_tags: false,
        style: CT::Style.new(fg: Theme::GREEN, bg: Theme::SURFACE, bold: true))
      @footer = CW::Box.new(parent: frame, height: 1, layout_hint: :bottom, parse_tags: false,
        style: CT::Style.new(fg: Theme::MUTED, bg: Theme::SURFACE))
      @screens = CW::StackedWidget.new(parent: frame, layout_hint: :center)
      @browser = RunBrowser.new(@store) do |name, id|
        @store.select_position(name)
        id ? @store.select_run(id) : @store.follow_current_run
        @browser_filter = @store.filter
        @store.filter = ""
        @screens.current_index = 1
        show_page(QuickPage::RunStats)
        refresh
      end
      browser_page = CW::Box.new
      browser_page.append(@browser)
      @screens.add_widget(browser_page)
      @outer = CW::Splitter.new(orientation: :vertical)
      @screens.add_widget(@outer)
      @body = CW::Splitter.new(orientation: :horizontal)
      @sidebar = CW::Splitter.new(orientation: :vertical)
      @positions_view = SidebarTable.new(width: "100%", height: "100%", keys: true, vi_keys: true, parse_tags: false, align: :left, cell_borders: false, column_spacing: 0)
      @positions_view.label = "Positions"
      @positions_view.search = false
      @runs_view = SidebarTable.new(width: "100%", height: "100%", keys: true, vi_keys: true, parse_tags: false, align: :left, cell_borders: false, column_spacing: 0)
      @runs_view.label = "Runs — API history"
      @runs_view.search = false
      @sidebar.add_widget @positions_view
      @sidebar.add_widget @runs_view
      @sidebar.set_stretch_factor(1, 1)
      quick = CW::Box.new(layout: CT::Layout::Dock.new)
      @page_heading = CW::Box.new(parent: quick, height: 1, layout_hint: :top, keys: true, parse_tags: false)
      @panels = CW::StackedWidget.new(parent: quick, layout_hint: :center)
      @overview = CW::ScrollableText.new(keys: true, vi_keys: true, parse_tags: true)
      @panels.add_widget @overview

      # Keep iTerm2 plots in the cell buffer so image layers cannot outlive a view.
      graph_type = CW::Media::Type::Glyph if @window.tput.emulator.iterm2? && CT::Config.media_backend.auto?
      yield_page = CW::Box.new(layout: CT::Layout::Dock.new)
      @yield_text = CW::ScrollableText.new(parent: yield_page, height: 4, layout_hint: :top, keys: true, parse_tags: true)
      @yield_chart = CW::GraphLineChart.new(parent: yield_page, show_legend: false, type: graph_type, layout_hint: :center)
      @yield_chart.axis_x.title = "Acquisition seconds"
      @yield_chart.axis_y.title = "bp"
      @yield_chart.axis_x.label_format = "%.0f"
      @yield_chart.axis_y.label_format = "%.2g"
      @panels.add_widget yield_page

      quality_page = CW::Box.new(layout: CT::Layout::Dock.new)
      @quality_text = CW::ScrollableText.new(parent: quality_page, height: 4, layout_hint: :top, keys: true, parse_tags: true)
      @histogram = CW::GraphBar.new(parent: quality_page, layout_hint: :center, bar_width: 4, bar_spacing: 1, colors: [Theme::GREEN])
      @qscore_histogram = CW::GraphBar.new(parent: quality_page, layout_hint: :center, bar_width: 3, bar_spacing: 1, colors: [Theme::TURQUOISE])
      @qscore_chart = CW::GraphLineChart.new(parent: quality_page, title: "Q score over time", type: graph_type, layout_hint: :center)
      @qscore_chart.axis_x.title = "Acquisition seconds"
      @qscore_chart.axis_y.title = "Q"
      @qscore_chart.axis_x.label_format = "%.0f"
      @panels.add_widget quality_page

      device_page = CW::Box.new(layout: CT::Layout::Dock.new)
      @device_text = CW::ScrollableText.new(parent: device_page, height: 4, layout_hint: :top, keys: true, vi_keys: true, parse_tags: true)
      @temperature_chart = CW::GraphLineChart.new(parent: device_page, title: "Temperature history", type: graph_type, layout_hint: :center)
      @temperature_chart.axis_x.title = "Acquisition seconds"
      @temperature_chart.axis_y.title = "°C"
      @temperature_chart.axis_x.label_format = "%.0f"
      @bias_chart = CW::GraphLineChart.new(parent: device_page, title: "Bias voltage history", type: graph_type, layout_hint: :center)
      @bias_chart.axis_x.title = "Acquisition seconds"
      @bias_chart.axis_y.title = "mV"
      @bias_chart.axis_x.label_format = "%.0f"
      @panels.add_widget device_page
      @pores = PoreMap.new
      @panels.add_widget @pores
      activity_page = CW::Box.new(layout: CT::Layout::Dock.new)
      @activity_text = CW::ScrollableText.new(parent: activity_page, height: 4, layout_hint: :top, keys: true, parse_tags: true)
      @activity_axis = CW::Box.new(parent: activity_page, height: 1, layout_hint: :bottom, parse_tags: false,
        style: CT::Style.new(fg: Theme::MUTED))
      @activity_chart = CW::GraphStackedBar.new(parent: activity_page, layout_hint: :center, bar_width: 1, bar_spacing: 0)
      @panels.add_widget activity_page
      update_graph_visibility
      @body.add_widget @sidebar
      @body.add_widget quick
      @body.sizes = [1, 2]
      @events_view = CW::Log.new(max_lines: 2000, keys: true, vi_keys: true, parse_tags: false)
      @outer.add_widget @body
      @outer.add_widget @events_view
      @outer.sizes = [4, 1]

      @positions_view.on(CT::Event::ItemSelected) do |event|
        unless @refreshing
          index = event.index - 1
          @store.select_position(@position_keys[index]?) if index >= 0
          refresh
        end
      end
      @runs_view.on(CT::Event::ItemSelected) do |event|
        unless @refreshing
          index = event.index - 1
          @store.select_run(@run_keys[index]?) if index >= 0
          refresh
        end
      end
      @window.on(CT::Event::Resize) { adapt; refresh }
      @window.on(CT::Event::KeyPress) { |event| key(event) }
      adapt
      refresh
      @browser.focus
    end

    # Width of two aligned metric fields, their gap and the series swatch.
    METRIC_LABEL_WIDTH = 15
    METRIC_VALUE_WIDTH = 10
    METRIC_PAIR_WIDTH  = 2 * (METRIC_LABEL_WIDTH + 1 + METRIC_VALUE_WIDTH) + 4 + 2

    def adapt
      # Use the same proportions as the splitter, including a user's divider
      # adjustment. Only fold the sidebar when the two panes no longer fit.
      weights = @body.save_state
      span = Math.max(0, @window.awidth - 1)
      side = (span.to_i64 * weights.first // weights.sum).to_i
      minimum_side = "Position State".size + 3 # frame and trailing table cell
      sidebar_focused = @window.focused.in?(@positions_view, @runs_view)
      @compact = side < minimum_side || span - side < METRIC_PAIR_WIDTH
      compact? ? @sidebar.hide : @sidebar.show
      focus_page if quick? && compact? && sidebar_focused && !@dialog
      @dialog.as?(Picker).try(&.fit_preview)
    end

    def refresh
      return if @window.destroyed?
      @refreshing = true
      if quick?
        pages = available_pages
        unless pages.includes?(@page)
          fallback = (@page.q_histogram? || @page.q_over_time?) && pages.includes?(QuickPage::ReadLength)
          show_page(fallback ? QuickPage::ReadLength : QuickPage::RunStats)
        end
        @page_heading.content = page_heading
        @header.content = header
        update_graph_visibility
        update_lists
        update_detail
        @pores.refresh(@store.position) if @page.channel_states?
        if dialog = @dialog.as?(SignalDialog)
          @store.reconcile_trace
          dialog.refresh
        end
        update_events
      else
        @browser.refresh_rows
        @header.content = " MinKNOW   o Sequencing Overview   e Experiments   ·   #{@store.connection}"
      end
      @dialog.as?(DetailsDialog).try(&.refresh)
      @footer.content = footer
      view = {@store.generation, @screens.current_index, @page}
      if @last_view && @last_view != view
        # Terminal-owned graph images are outside Crysterm's cell diff.
        @window.clear_device
        @window.invalidate_region(0, @window.awidth, 0, @window.aheight)
      end
      @last_view = view
      @window.update
    ensure
      @refreshing = false
    end

    private def page_heading
      width = @page_heading.content_width
      full = " Quick view  ·  #{@page.title}   [ prev   ] next   g pages"
      return full if display_width(full) <= width
      hints = "   [ ] page   g pages"
      fit_cell(" #{@page.title}", Math.max(1, width - display_width(hints))) + hints
    end

    private def header : String
      status = @store.connection
      status += " · SIMULATED" if @store.position.try(&.simulated?) && !status.includes?("[DEMO]")
      status = fit_cell(status, @window.awidth // 3)
      width = Math.max(1, @window.awidth - display_width(status) - 3)
      context = if position = @store.position
                  selection_context(position, width)
                else
                  "minknow-tui  ·  Host  ·  #{@store.endpoint}"
                end
      left = fit_cell(context, width)
      " #{left}#{" " * (width - display_width(left) + 1)}#{status}"
    end

    private def selection_context(position : Position, width : Int32) : String
      live = position.connected? ? "LIVE" : "LAST KNOWN"
      if @store.tab == 4
        return "#{live} #{position.name}  ·  Current channels  ·  #{position.status}" if position.current_acquisition
        return "#{position.name}  ·  Current channels  ·  #{position.status}"
      end
      return "#{position.name}  ·  #{position.status}" unless run = @store.run
      current = run.id == position.current_run && (!@store.acquisition_id || @store.acquisition_id == position.current_acquisition)
      prefix = "#{current ? live : "HISTORY"} #{position.name}  ·  #{run.start_label}  ·  "
      suffix = ""
      if run.acquisitions.size > 1 && (index = run.acquisitions.index(@store.acquisition_id))
        suffix = "  ·  Acq #{index + 1}/#{run.acquisitions.size}"
      end
      prefix + fit_cell(run.label, Math.max(1, width - display_width(prefix + suffix))) + suffix
    end

    private def footer : String
      case @dialog
      when SignalDialog    then return " Esc back to Channel states"
      when Picker          then return " ↑↓ choose  Enter select  #{@dialog.as(Picker).preview ? "Tab details  " : ""}Esc cancel"
      when TextDialog      then return " ↑↓ scroll  Esc close"
      when CW::InputDialog then return " Enter apply  Esc cancel"
      end
      unless quick?
        filter = @store.filter.empty? ? "/ filter" : "Filter: #{fit_cell(@store.filter, 20)}"
        return fit_hints(["↑↓ choose", "Enter open", filter, "Esc back/clear", "? help", "q quit", "i details"])
      end
      unless @store.filter.empty?
        hints = (graph_hints + ["i details", "? help", "q quit"]).join("  ")
        filter = fit_cell(@store.filter, Math.max(1, @window.awidth - display_width(hints) - 21))
        return " Filter: #{filter}  Esc clear  #{hints}"
      end
      quick_footer
    end

    private def quick_footer
      hints = ["Esc back"] + graph_hints + ["? help", "q quit", "p positions"]
      hints << "r runs" if @store.position
      hints << "a acq" if @store.run && !@page.channel_states?
      hints << "i details"
      fit_hints(hints)
    end

    private def fit_hints(hints)
      String.build do |io|
        remaining = @window.awidth
        hints.each do |hint|
          gap = remaining == @window.awidth ? " " : "  "
          width = display_width(hint) + gap.size
          next if width > remaining
          io << gap << hint
          remaining -= width
        end
      end
    end

    private def graph_hints : Array(String)
      if @store.tab == 4 && (p = @store.position)
        return p.trace_available? ? ["←↑↓→ channel", "t trace"] : ["←↑↓→ channel"]
      end
      return [] of String unless @store.acquisition_id
      case @store.tab
      when 2
        keys = [] of String
        keys << "h range" if @page.read_length?
        keys
      when 5 then ["d detail", "u unit"]
      else        [] of String
      end
    end

    private def qscore_enabled? : Bool
      !!@store.acquisition_id && @store.detail.basecalling_enabled == true
    end

    private def matching_runs : Array(Run)
      runs = @store.position.try(&.history) || [] of Run
      runs.select { |run| "#{run.label} #{run.id} #{run.experiment}".downcase.includes?(@store.filter.downcase) }
    end

    private def matching_positions : Array(Position)
      @store.positions.values.sort_by!(&.name).select { |position| "#{position.name} #{position.status} #{position.error}".downcase.includes?(@store.filter.downcase) }
    end

    private def update_lists
      values = matching_positions
      @position_keys = [nil.as(String?)] + values.map { |position| position.name.as(String?) }
      width = @positions_view.content_width
      longest_state = Math.max("Overview".size, values.max_of? { |position| display_width(position.status) } || 0)
      state_width = longest_state.clamp(1, Math.max(1, width - "Position".size - 2))
      device_width = Math.max("Device".size, values.max_of? { |position| display_width(device_label(position)) } || 0)
      with_device = "Position".size + state_width + device_width + 3 <= width
      position_width = Math.max(1, width - state_width - (with_device ? device_width + 3 : 2))
      rows = with_device ? [["Position", "Device", "State"], ["Host", "—", "Overview"]] : [["Position", "State"], ["Host", "Overview"]]
      values.each do |position|
        row = [fit_cell(position.name, position_width)]
        row << device_label(position) if with_device
        row << fit_cell(position.status, state_width)
        rows << row
      end
      @positions_view.rows = rows unless @positions_view.rows == rows
      if @position_row_count != rows.size
        # Fit a few devices and give the remaining height to run history.
        # Only reset on row-count changes, so manual divider moves persist.
        # The stylesheet's two border rows may not be resolved before first paint.
        @sidebar.sizes = [Math.min(8, rows.size + 2), 1]
        @position_row_count = rows.size
      end
      @positions_view.current_index = (@position_keys.index(@store.position_id) || 0) + 1
      update_runs_list
    end

    private def update_runs_list
      runs = matching_runs
      @run_keys = runs.map(&.id)
      states = runs.map { |run| short_run_state(run.state) }
      state_width = Math.max("State".size, states.max_of? { |state| display_width(state) } || 0)
      started_width = "› 12/31 23:59".size
      width = @runs_view.content_width
      samples = runs.map { |run| run.sample.empty? ? "(no sample)" : run.sample }
      widest_sample = samples.reduce("Sample".size) { |width_so_far, sample| Math.max(width_so_far, display_width(sample)) }
      with_started = started_width + widest_sample + state_width + 3 <= width
      sample_width = Math.max(1, width - state_width - (with_started ? started_width + 3 : 2))
      rows = with_started ? [["  Started", "Sample", "State"]] : [["Sample", "State"]]
      runs.each_with_index do |run, index|
        row = [fit_cell(samples[index], sample_width), states[index]]
        if with_started
          marker = run.id == @store.run_id ? "› " : "  "
          row.unshift(marker + (run.started_at ? run.start_label : "—"))
        end
        rows << row
      end
      @runs_view.rows = rows unless @runs_view.rows == rows
      @runs_view.current_index = (@run_keys.index(@store.run_id) || 0) + 1 unless runs.empty?
      @runs_view.label = "Runs · #{MinknowTui.text(@store.position_id || "Host")} · r Browse"
    end

    private def short_run_state(state : String) : String
      case state
      when "Completed"                                                        then "Done"
      when "Stopped By User"                                                  then "User stop"
      when .starts_with?("Waiting For ")                                      then "Waiting"
      when .starts_with?("Finished With "), .starts_with?("Finished Unable ") then "Error"
      else                                                                         fit_cell(state, 9)
      end
    end

    private def device_label(position : Position) : String
      type = position.device_type
      case type.downcase.gsub('_', ' ')
      when "minion"                                   then "MinION"
      when "gridion"                                  then "GridION"
      when "promethion"                               then "PromethION"
      when "p2 solo", "promethion 2 solo"             then "P2 Solo"
      when "p2 integrated", "promethion 2 integrated" then "P2"
      when "minion mk1c"                              then "Mk1C"
      when "minion mk1d"                              then "Mk1D"
      else                                                 present(type)
      end
    end

    private def history_elapsed(run : Run) : String
      position = @store.position
      now = if position && run.id == position.current_run
              position.connected? ? Time.utc : position.updated_at
            end
      run.elapsed(now)
    end

    private def display_width(value : String) : Int32
      Tput::Unicode.str_width(value, @window.full_unicode?)
    end

    private def fit_cell(value : String, width : Int32) : String
      return value if display_width(value) <= width
      bytes = Tput::Unicode.leading_byte_len(value, Math.max(0, width - 1), @window.full_unicode?)
      value.byte_slice(0, bytes) + "…"
    end

    private def update_detail
      unless position = @store.position
        @overview.content = String.build do |io|
          io << "  {bold}Host overview{/bold}\n"
          io << "  " << CT::Widget.escape_tags(@store.host_description) << "\n\n"
          overview_field(io, "Manager", @store.endpoint)
          fields = TabFields.new(@overview, 18, indent: 2)
          io << fields.pair("Core", @store.version, "Positions", @store.positions.size.to_s) << '\n'
          overview_field(io, "Distribution", @store.distribution)
          overview_field(io, "Connection", @store.connection)
          io << "\n"
          overview_field(io, "Disk (last known)", @store.disk)
          io << "\n  Select a position with p or the Positions pane."
          io << "\n  History is limited to runs available from the MinKNOW API."
        end
        {@yield_text, @quality_text, @device_text, @activity_text}.each(&.content=("Press p to select a position."))
        clear_charts
        return
      end
      metrics = @store.detail
      update_overview(position, metrics)
      update_device(position, metrics)
      unless @store.acquisition_id
        {@yield_text, @quality_text, @activity_text}.each(&.content=("No acquisition available for this selection."))
        clear_charts
        return
      end
      update_charts(metrics)
      update_yield(position, metrics)
      update_quality(position, metrics)
      update_activity(position, metrics)
    end

    private def temperature_field(position : Position, metrics : Metrics) : Tuple(String, String)
      temperature = metrics.temperature || position.live.temperature
      label = metrics.temperature ? metrics.temperature_label : "Current #{position.live.temperature_label}"
      {label, temperature ? "%.1f °C" % temperature : "—"}
    end

    private def percentage(value : Float64?) : String
      value.try { |number| "%.1f%%" % (number * 100) } || "—"
    end

    private def present(value : String) : String
      value.empty? ? "—" : MinknowTui.text(value)
    end

    private def run_timing(run : Run, position : Position, metrics : Metrics) : String
      return "Run elapsed: #{run.elapsed(nil)}" if run.ended_at || run.id != position.current_run
      now = position.connected? ? Time.utc : position.updated_at
      timing = "Run elapsed: #{run.elapsed(now)}"
      return timing unless now && (until_time = metrics.remaining_until)
      seconds = Math.max(0, (until_time - now).total_seconds.to_i64)
      value = "%02d:%02d:%02d" % {seconds // 3600, seconds // 60 % 60, seconds % 60}
      "#{timing}    Remaining: #{value}#{metrics.remaining_estimated? ? " (estimate)" : ""}"
    end

    private def overview_field(io : IO, label : String, value : String, color = Theme::TEXT)
      FieldLayout.write(io, label, value, color, @overview.content_width, @window.full_unicode?)
    end

    private def update_overview(position : Position, metrics : Metrics)
      @overview.content = String.build do |io|
        if run = @store.run
          color = case short_run_state(run.state)
                  when "Running"              then Theme::GREEN
                  when "Error"                then Theme::ERROR
                  when "Waiting", "User stop" then Theme::WARNING
                  else                             Theme::TEXT
                  end
          io << "  {#{color}-fg}{bold}" << CT::Widget.escape_tags(run.state) << "{/bold}{/#{color}-fg}"
          unless run.phase == "Unknown"
            io << "  {#{Theme::MUTED}-fg}" << CT::Widget.escape_tags(run.phase) << "{/#{Theme::MUTED}-fg}"
          end
          io << "\n"
          overview_field(io, "Sample", present(run.sample))
          overview_field(io, "Experiment", present(run.experiment))
          overview_field(io, "Started", run.started_at.try(&.to_local.to_s("%Y-%m-%d %H:%M:%S %Z")) || "—")
          if ended_at = run.ended_at
            overview_field(io, "Ended", ended_at.to_local.to_s("%Y-%m-%d %H:%M:%S %Z"))
          end
          run_timing(run, position, metrics).split("    ").each do |timing|
            label, _, value = timing.partition(": ")
            overview_field(io, label, value)
          end
          io << "\n"
          fields = TabFields.new(@overview, 18, indent: 2)
          io << fields.pair("Acquired reads", MinknowTui.number(metrics.reads), "Estimated yield", MinknowTui.number(metrics.estimated_bases, "b")) << '\n'
          n50 = MinknowTui.number(metrics.estimated_n50, "b")
          if metrics.basecalling_enabled == false
            io << fields.pair("Basecalling", "Disabled", "N50 estimated", n50) << '\n'
          else
            io << fields.pair("Pass yield", MinknowTui.number(metrics.pass_bases, "b"), "Fail yield", MinknowTui.number(metrics.fail_bases, "b")) << '\n'
            io << fields.pair("N50 basecalled", MinknowTui.number(metrics.n50, "b"), "N50 estimated", n50) << '\n'
          end
          sensor, temperature = temperature_field(position, metrics)
          io << fields.pair("Pore occupancy", percentage(metrics.occupancy), sensor, temperature) << '\n'
          io << "\n"
          overview_field(io, "Kit", present(run.kit))
          overview_field(io, "Basecall model", present(metrics.basecall_model))
          issue = capability(position, "summary", received: !metrics.updated_at.nil?)
          overview_field(io, "Summary", issue, Theme::WARNING) unless issue.empty?
        else
          io << "  No run available.\n\n"
        end
        overview_field(io, "Current flow cell", "#{present(position.flow_cell)}  #{position.product}")
        overview_field(io, "Position API", position_api(position), Theme::WARNING) unless position.connected?
        overview_field(io, "Error", position.error, Theme::ERROR) unless position.error.empty?
      end
    end

    private def position_api(position : Position) : String
      position.connected? ? "Available" : (position.capabilities["flow_cell"]? || position.capabilities["activity"]? || "Connecting")
    end

    private def inspect_details
      return inspect_browser_row unless quick?
      p = @store.position
      return inspect_position(p.name) if p && @window.focused == @positions_view
      inspect_quick_view(p)
    end

    private def inspect_quick_view(p : Position?)
      pores = @store.tab == 4
      dialog = DetailsDialog.new(@window, pores ? "Current device details" : "Details")
      if p
        device_details(dialog, p) if pores
        if run = pores ? p.runs[p.current_run]? : @store.run
          dialog.section("Protocol run")
          run_fields(run) { |label, value| dialog.field(label, value) }
        end
        dialog.section("Acquisition")
        dialog.field("Acquisition ID", (pores ? p.current_acquisition : @store.acquisition_id) || "none")
        acquisition_details(dialog, @store.detail) if !pores && @store.acquisition_id
        device_details(dialog, p) unless pores
      end
      connection_details(dialog, p)
      track dialog
    end

    private def inspect_browser_row
      return unless key = @browser.selected_key
      name, id = key
      case @browser.view
      in .experiments?
        runs = @store.positions.values.flat_map(&.runs.values).select { |run| run.experiment == name }
        dialog = DetailsDialog.new(@window, "Experiment details")
        dialog.field("Experiment", name.empty? ? "(unnamed experiment)" : name)
        dialog.field("Runs", runs.size.to_s)
      in .runs?
        return unless run = @store.positions[name]?.try(&.runs[id]?)
        dialog = DetailsDialog.new(@window, "Run details — #{name}")
        dialog.field("Position", name)
        dialog.field("State", run.state)
        run_fields(run) { |label, value| dialog.field(label, value) }
        dialog.field("Ended", run.ended_at.try(&.to_local.to_s) || "—")
      in .positions?
        return inspect_position(name)
      end
      track dialog
    end

    private def inspect_position(name)
      @store.inspected_position_id = name
      dialog = DetailsDialog.new(@window, "Position details — #{name}")
      dialog.live_fields = ->(details : DetailsDialog) { position_diagnostics(details, name) }
      dialog.on(CT::Event::Finished) { @store.inspected_position_id = nil }
      track dialog
    end

    private def position_diagnostics(dialog : DetailsDialog, name : String) : Nil
      unless position = @store.positions[name]?
        dialog.field("Position", "#{name} is no longer connected")
        return
      end
      dialog.field("State", position.status)
      dialog.field("Error", position.error, Theme::ERROR) unless position.error.empty?
      dialog.section("Recent position events · newest first")
      events = @store.position_events(name).last(10)
      if events.empty?
        dialog.field("Messages", "No retained events for #{name}")
      else
        events.reverse_each do |event|
          dialog.field(event.time.to_local.to_s("%Y-%m-%d %H:%M:%S"), "[#{event.level}] #{event.message}")
        end
      end
      dialog.field("Log API", position.capabilities["user_messages"]? || (position.port ? "Waiting for messages" : "No position endpoint"))
      dialog.section("Device")
      dialog.field("Device", "#{position.device} #{position.device_type}".strip)
      dialog.field("Flow cell", present(position.flow_cell))
      connection_details(dialog, position)
    end

    private def connection_details(dialog : DetailsDialog, position : Position?)
      dialog.section("Connection")
      dialog.field("Manager", @store.endpoint)
      dialog.field("Connection", @store.connection)
      dialog.field("Core", @store.version)
      dialog.field("Distribution", @store.distribution)
      if position
        dialog.field("Position endpoint", @store.endpoint.sub(/:\d+$/, "") + ":" + (position.port.try(&.to_s) || "unavailable"))
        api_details(dialog, "Position APIs", position.capabilities)
      end
      api_details(dialog, "Host APIs", @store.capabilities)
    end

    private def device_details(dialog : DetailsDialog, p : Position)
      dialog.section("Device")
      dialog.field("Position", p.name + (p.simulated? ? " [SIMULATED]" : ""))
      dialog.field("Device", "#{p.device}  #{p.device_type}".strip)
      dialog.field("State", p.status)
      dialog.field("Error", p.error, Theme::ERROR) unless p.error.empty?
      dialog.field("Current flow cell", "#{present(p.flow_cell)}  #{p.product} (#{p.channels} channels)")
      dialog.field("Software", p.software)
      dialog.field("Position API", position_api(p), p.connected? ? Theme::TEXT : Theme::WARNING)
    end

    private def api_details(dialog : DetailsDialog, title : String, capabilities : Hash(String, String))
      return if capabilities.empty?
      dialog.section(title)
      capabilities.keys.sort!.each do |key|
        status = capabilities[key]
        color = case status
                when "Authentication required", .starts_with?("TLS error"), .starts_with?("Invalid MINKNOW_TRUSTED_CA") then Theme::ERROR
                when .starts_with?("Reconnecting")                                                                      then Theme::WARNING
                else                                                                                                         Theme::TEXT
                end
        dialog.field(key, status, color)
      end
    end

    private def run_fields(run : Run, &)
      yield "Sample", present(run.sample)
      yield "Experiment", present(run.experiment)
      yield "Started", run.started_at.try(&.to_local.to_s) || "—"
      yield "Run", run.id
      yield "Protocol", present(run.protocol)
      yield "Kit", present(run.kit)
      yield "Output", present(run.output)
    end

    private def acquisition_details(dialog : DetailsDialog, m : Metrics)
      dialog.field("Basecall model", present(m.basecall_model))
      dialog.field("Barcoding kits", present(m.barcoding_kits))
      dialog.field("Alignment reference", present(m.alignment_reference))
      dialog.field("Alignment BED", present(m.alignment_bed))
      dialog.field("Pore occupancy", percentage(m.occupancy))
      dialog.field("Summary received", m.updated_at.try(&.to_local.to_s("%H:%M:%S %Z")) || "not received")
      unless m.channel_states.empty?
        dialog.section("Channel time fractions")
        m.channel_states.each { |name, value| dialog.field(name, "%.1f%%" % value) }
      end
    end

    private def update_yield(position : Position, metrics : Metrics)
      # Each field has a 15-cell label, a space and a 10-cell value.
      paired = @yield_text.content_width >= METRIC_PAIR_WIDTH
      separator = paired ? "    " : "\n"
      status = capability(position, "yield", received: !metrics.estimated.points.empty?)
      # Keep room for API status so its arrival doesn't move the chart.
      rows = Math.min(paired ? 5 : 8, Math.max(4, @panels.aheight // 2))
      @yield_text.height = rows unless @yield_text.height == rows
      @yield_text.content = String.build do |io|
        {
          {"Pass yield", metrics.pass_bases, "Pass basecalls", metrics.pass_calls, Theme::GREEN},
          {"Fail yield", metrics.fail_bases, "Fail basecalls", metrics.fail_calls, Theme::ERROR},
          {"Estimated yield", metrics.estimated_bases, "Acquired reads", metrics.reads, Theme::TURQUOISE},
        }.each do |yield_label, bases, reads_label, reads, color|
          io << "{#{color}-fg}■{/} "
          io << metric_field(yield_label, MinknowTui.number(bases, "b")) << separator
          io << metric_field(reads_label, MinknowTui.number(reads)) << '\n'
        end
        io << "{#{Theme::MUTED}-fg}#{"Basecaller".ljust(15)}{/} "
        io << (metrics.basecalling_enabled == false ? "Disabled" : "#{percentage(metrics.processed)} processed / skipped")
        io << '\n' << CT::Widget.escape_tags(status) unless status.empty?
      end
    end

    private def metric_field(label : String, value : String)
      "{#{Theme::MUTED}-fg}#{label.ljust(METRIC_LABEL_WIDTH)}{/} #{value.rjust(METRIC_VALUE_WIDTH)}"
    end

    private def update_quality(position : Position, metrics : Metrics)
      fields = TabFields.new(@quality_text, 15)
      case @page
      when QuickPage::ReadLength
        heading = "X: #{CT::Widget.escape_tags(metrics.histogram_unit)}  ·  Peak bin: #{MinknowTui.number(@histogram.values.max?)} reads"
        heading += "  ·  Basecalling off" if metrics.basecalling_enabled == false
        reads = metrics.histogram.empty? ? "—" : MinknowTui.number(metrics.histogram.sum(&.count))
        rows = [heading,
                fields.pair("Read count", reads, "Range", full_histogram? ? "Full range" : "Trim 1% each end"),
                fields.pair("N50 basecalled", MinknowTui.number(metrics.n50, "b"), "N50 estimated", MinknowTui.number(metrics.estimated_n50, "b"))]
        fields.show(rows, capability(position, "read_lengths", received: !metrics.histogram.empty?))
      when QuickPage::QHistogram
        rows = [fields.pair("Modal Q", MinknowTui.number(metrics.qscore_modal), "Peak bin", "#{MinknowTui.number(@qscore_histogram.values.max?)} reads")]
        fields.show(rows, capability(position, "qscore_histogram", received: !metrics.qscore_histogram.empty?))
      when QuickPage::QOverTime
        median = MinknowTui.number(metrics.qscore_medians.points.last?.try(&.[1]))
        rows = [fields.pair("Latest median Q", median, "Statistic", "60-min approx. median")]
        fields.show(rows, capability(position, "qscore_time", received: !metrics.qscore_medians.points.empty?))
      end
    end

    private def update_device(position : Position, metrics : Metrics)
      key, series = @page.bias_voltage? ? {"bias_voltage", metrics.bias_voltages} : {"temperature_history", metrics.temperatures}
      fields = TabFields.new(@device_text, 18)
      rows = [fields.pair("Current device", present(position.device), "Model", present(position.device_type)),
              fields.pair("Current flow cell", present(position.flow_cell), "Product", present(position.product)),
              fields.pair("State", present(position.status), "Channels", position.channels.to_s)]
      sensor, temperature = temperature_field(position, metrics)
      if !@page.bias_voltage?
        rows << fields.field(sensor, temperature)
      else
        voltage = series.points.last?.try { |point| "%.1f mV" % point[1] } || "—"
        rows << fields.pair(sensor, temperature, "Bias voltage", voltage)
      end
      rows << fields.field("Error", position.error) unless position.error.empty?
      fields.show(rows, capability(position, key, received: !series.points.empty?))
    end

    private def update_activity(position : Position, metrics : Metrics)
      return unless @store.tab == 5
      buckets = metrics.activity_buckets(@activity_detailed, @activity_percent)
      fields = TabFields.new(@activity_text, 15)
      if buckets.empty?
        fields.show(["{bold}Pore activity{/bold}  ·  No data yet"], capability(position, "duty_time"))
        @activity_chart.values = [] of Array(Float64)
        @last_activity_signature = nil
        @activity_axis.content = ""
        return
      end
      columns = Math.max(1, @activity_chart.content_width)
      step = buckets.last.finish - buckets.last.start
      finish = buckets.last.finish
      start = Math.max(buckets.first.start, finish - columns.to_i64 * step).to_i
      count = (finish - start) // step
      visible = buckets.select { |bucket| bucket.start >= start }
      signature = {metrics.duty_buckets, metrics.state_styles, metrics.sample_rate, @activity_detailed, @activity_percent, columns}.hash
      if signature != @last_activity_signature
        @last_activity_signature = signature
        names = activity_names(buckets, metrics)
        @activity_chart.segment_labels = names.map { |name| @activity_detailed ? metrics.state_styles[name]?.try(&.label) || name : name }
        @activity_chart.colors = names.map { |name| activity_color(name, metrics) }
        @activity_chart.maximum = @activity_percent ? 100.0 : nil
        values = visible.to_h { |bucket| {bucket.start, names.map { |name| bucket.states[name]? || 0.0 }} }
        gap = Array.new(names.size, 0.0)
        # Give equal-duration buckets equal shares of the plot, rounded to cells.
        @activity_chart.values = Array.new(columns) { |column| values.fetch(start + (column * count // columns) * step, gap) }
        @activity_chart.labels = nil
      end
      unit = @activity_percent ? "Channel time (%)" : metrics.sample_rate ? "Channel-seconds" : "State samples"
      left = "#{start // 60} min"
      right = "#{finish // 60} min"
      @activity_axis.content = left + " " * Math.max(1, columns - left.size - right.size) + right
      elapsed = "#{start // 60}–#{finish // 60} min"
      interval = "#{(visible.first.finish - visible.first.start) // 60} min"
      rows = ["{bold}Pore activity{/bold}  ·  #{@activity_detailed ? "Detailed" : "Grouped"}",
              fields.pair("Elapsed", elapsed, "Bucket width", interval),
              fields.pair("Pore occupancy", percentage(metrics.occupancy), "Unit", unit)]
      fields.show(rows, capability(position, "duty_time", received: true))
    end

    private def activity_names(buckets : Array(DutyBucket), metrics : Metrics) : Array(String)
      buckets.flat_map(&.states.keys).uniq!.sort_by! do |name|
        if @activity_detailed
          {metrics.state_styles[name]?.try(&.order) || UInt32::MAX, name}
        else
          order = metrics.state_styles.values.select { |style| style.group == name }.min_of?(&.order) || UInt32::MAX
          {order, name}
        end
      end
    end

    private def activity_color(name : String, metrics : Metrics) : String
      style = if @activity_detailed
                metrics.state_styles[name]?
              else
                metrics.state_styles.values.find { |item| item.group == name }
              end
      color = @activity_detailed ? style.try(&.terminal_colour) : style.try(&.group_terminal_colour)
      color || Theme.channel_appearance(name)[1]
    end

    private def update_graph_visibility
      selected = !@store.acquisition_id.nil?
      @yield_chart.visible = selected
      @activity_chart.visible = selected
      @histogram.visible = selected && @page.read_length?
      @qscore_histogram.visible = selected && @page.q_histogram?
      @qscore_chart.visible = selected && @page.q_over_time?
      @temperature_chart.visible = selected && !@page.bias_voltage?
      @bias_chart.visible = selected && @page.bias_voltage?
    end

    private def capability(p : Position, key : String, received = false) : String
      return "No acquisition selected." unless @store.acquisition_id
      value = p.capabilities["detail.#{key}"]?
      return received ? "" : "Waiting for API data" unless value
      value.starts_with?("Available") ? "" : value
    end

    private def clear_charts
      @yield_chart.clear_series
      @temperature_chart.clear_series
      @bias_chart.clear_series
      @qscore_chart.clear_series
      @histogram.values = [] of Float64
      @qscore_histogram.values = [] of Float64
      @activity_chart.values = [] of Array(Float64)
      @last_activity_signature = nil
      @activity_axis.content = ""
      @last_chart_signature = ""
    end

    private def update_charts(m : Metrics)
      # Avoid rebuilding graph chrome on every clock tick.
      signature = {m.pass.points, m.fail.points, m.estimated.points, m.temperatures.points, m.bias_voltages.points,
                   m.qscore_medians.points, m.histogram, m.qscore_histogram, full_histogram?, @panels.content_width}.hash.to_s
      return if signature == @last_chart_signature
      @last_chart_signature = signature
      @yield_chart.clear_series
      @yield_chart.add_line("Pass", m.pass.points, Theme::GREEN) unless m.pass.points.empty?
      @yield_chart.add_line("Fail", m.fail.points, Theme::ERROR) unless m.fail.points.empty?
      @yield_chart.add_line("Estimated", m.estimated.points, Theme::TURQUOISE) unless m.estimated.points.empty?
      @yield_chart.refresh
      @temperature_chart.clear_series
      @temperature_chart.add_line(m.temperature_label, m.temperatures.points, Theme::WARNING) unless m.temperatures.points.empty?
      @temperature_chart.refresh
      @bias_chart.clear_series
      @bias_chart.add_line("Bias voltage", m.bias_voltages.points, Theme::TURQUOISE) unless m.bias_voltages.points.empty?
      @bias_chart.refresh
      @qscore_chart.clear_series
      # Keep flat/singleton data away from the bottom edge of the raster.
      @qscore_chart.axis_y.minimum = m.qscore_medians.points.min_of?(&.[1]).try { |value| value - 0.5 }
      @qscore_chart.axis_y.maximum = m.qscore_medians.points.max_of?(&.[1]).try { |value| value + 0.5 }
      @qscore_chart.axis_x.maximum = m.qscore_medians.points.size == 1 ? m.qscore_medians.points.first[0] + 60 : nil
      unless m.qscore_medians.points.empty?
        if m.qscore_medians.points.size == 1
          @qscore_chart.add_scatter("Median Q", m.qscore_medians.points, Theme::TURQUOISE)
        else
          @qscore_chart.add_line("Median Q", m.qscore_medians.points, Theme::TURQUOISE)
        end
      end
      @qscore_chart.refresh
      width = Math.max(1, @panels.content_width)
      bars = m.histogram_bars(Math.max(1, (width + 1) // 5), full_histogram?)
      fit_histogram(@histogram, bars, width)
      qbars = m.qscore_bars(Math.max(1, (width + 1) // 4))
      fit_histogram(@qscore_histogram, qbars, width)
    end

    private def fit_histogram(chart, bins, width)
      # Rebin to fit the actual pane (including after a divider drag). The
      # graph widget silently drops the first bins if its bars overflow.
      chart.bar_width = Math.max(1, (width + 1) // Math.max(1, bins.size) - 1)
      chart.values = bins.map(&.count)
      chart.labels = bins.map(&.label)
    end

    private def update_events
      name = @store.position_id
      run = @store.run
      if name && run && run.id != @store.position.try(&.current_run)
        label = "Events — #{name} during protocol run · #{run.start_label}"
        if (start = run.started_at) && (finish = run.ended_at)
          events = @store.position_events(name).select { |event| start <= event.time <= finish }
          empty_message = "No retained position events in this run's time range."
        else
          events = [] of Event
          empty_message = "Run time range unavailable; cannot place events in this run."
        end
        display_events(label, events, empty_message, "%m/%d %H:%M:%S")
      else
        label = name ? "Live events — Host + #{name}" : "Live events — Host"
        display_events(label, @store.visible_events, "", "%H:%M:%S")
      end
    end

    private def display_events(label, events, empty_message, stamp)
      changed = @events_view.label != label
      @events_view.label = label if changed
      empty_message = "" unless events.empty?
      keys = events.map(&.key)
      if !changed && empty_message == @empty_log_message && keys.first(@event_keys.size) == @event_keys
        events.skip(@event_keys.size).each { |event| @events_view.add format_event(event, stamp) }
      else
        @events_view.content = events.empty? ? empty_message : events.map { |event| format_event(event, stamp) }.join("\n")
      end
      @event_keys = keys
      @empty_log_message = empty_message
    end

    private def format_event(event : Event, stamp) : String
      "#{event.time.to_local.to_s(stamp)} [#{event.level}] #{event.source}: #{event.message}"
    end

    private def track(dialog : CT::Widget::Dialog)
      previous_focus = @window.focused
      previous_page = @page
      @dialog = dialog
      dialog.on(CT::Event::Finished) do
        finish_dialog(dialog, previous_focus, previous_page)
      end
      dialog.open
    end

    private def finish_dialog(dialog, previous_focus, previous_page)
      @dialog = nil
      dialog.destroy
      if previous_focus.try(&.visible_in_tree?) && @page == previous_page
        previous_focus.try(&.focus)
      elsif quick?
        focus_page
      else
        @browser.focus
      end
      refresh
    end

    def pick_position
      values = matching_positions
      keys = [nil.as(String?)] + values.map { |position| position.name.as(String?) }
      labels = ["Host overview"] + values.map { |position| "#{MinknowTui.text(position.name)}  #{device_label(position)}  #{position.status}" }
      picker = Picker.new(@window, "Positions", labels, keys.index(@store.position_id) || 0) do |i|
        id = keys[i]
        @store.select_position(id) if id.nil? || @store.positions.has_key?(id)
      end
      track picker
    end

    def pick_run
      unless position = @store.position
        return track TextDialog.new(@window, "Runs", "Press p to select a position first.")
      end
      values = matching_runs.reject { |run| run.id == position.current_run }
      current = position.runs[position.current_run]?
      labels = [current ? "Follow current run  ·  #{current.start_label}  #{current.label}" : "Follow current run  ·  waiting for next run"]
      previews = [current ? history_details(current) : "Follow the next run when it starts."]
      names = values.map { |run| "#{run.start_label}  #{run.label}  #{run.state}" }
      counts = names.tally
      values.each_with_index do |run, i|
        row = names[i]
        row += "  #{run.id}" if counts[row] > 1
        labels << "#{run.id == @store.run_id ? "› " : "  "}#{row}"
        previews << history_details(run)
      end
      initial = values.index { |run| run.id == @store.run_id }
      picker = Picker.new(@window, "Runs — #{position.name}", labels, initial ? initial + 1 : 0, previews: previews) do |i|
        next unless position == @store.position
        if i == 0
          @store.follow_current_run
        elsif position.runs.has_key?(values[i - 1].id)
          @store.select_run(values[i - 1].id)
        end
        show_page(QuickPage::RunStats) if @page.channel_states?
      end
      track picker
    end

    private def history_details(run : Run) : String
      String.build do |io|
        io << "State: " << run.state << " / " << run.phase << "    Duration: " << history_elapsed(run)
        io << '\n'
        run_fields(run) { |label, value| io << label << ": " << value << '\n' }
        io << "Ended: " << (run.ended_at.try(&.to_local.to_s) || "—")
        io << "\nAcquisitions: " << run.acquisitions.size
      end
    end

    def pick_acquisition
      return if @store.tab == 4
      run = @store.run
      if !run || run.acquisitions.empty?
        return track TextDialog.new(@window, "Acquisitions", "No acquisitions available for this selection.")
      end
      values = run.acquisitions.dup
      labels = values.map_with_index { |id, i| "#{i + 1}/#{values.size}  #{id}#{id == @store.position.try(&.current_acquisition) ? "  (live)" : ""}" }
      position = @store.position
      picker = Picker.new(@window, "Acquisitions — #{run.label}", labels, values.index(@store.acquisition_id) || 0) do |i|
        id = values[i]
        @store.select_acquisition(id) if @store.position == position && @store.run_id == run.id && @store.run.try(&.acquisitions.includes?(id))
      end
      track picker
    end

    private def control_key(event : CT::Event::KeyPress) : Bool
      case event.key
      when Tput::Key::CtrlQ, Tput::Key::CtrlC then @window.quit
      when Tput::Key::Tab                     then @window.focus_next
      when Tput::Key::ShiftTab                then @window.focus_previous
      when Tput::Key::Escape
        # Closing the filter editor consumes this key before window shortcuts run.
        return true if event.accepted?
        if !@store.filter.empty?
          @store.filter = ""
        elsif quick?
          show_browser(@browser.view, @browser_filter)
        elsif @browser.view.runs?
          @browser.back_to_experiments
        end
        refresh
      else
        return false
      end
      true
    end

    private def key(event : CT::Event::KeyPress)
      return if @dialog
      case event.char
      when 'q'
        @window.quit
      when 'o' then show_browser(RunBrowser::View::Positions)
      when 'e' then show_browser(RunBrowser::View::Experiments)
      when 'i' then inspect_details
      when '?' then track HelpDialog.new(@window)
      when '/' then filter_dialog
      else
        return unless (quick? && quick_key(event.char)) || control_key(event)
      end
      event.accept
      refresh
    end

    private def quick_key(char : Char?) : Bool
      case char
      when '[', ']'
        pages = available_pages
        index = pages.index(@page) || 0
        show_page(pages[(index + (char == ']' ? 1 : -1)) % pages.size])
      when 'g' then choose_page
      when '1'..'9'
        page = QuickPage.from_value(char.ord - '1'.ord)
        show_page(page) if available_pages.includes?(page)
      when 'p' then pick_position
      when 'r' then pick_run
      when 'a' then pick_acquisition
      else          return view_key(char)
      end
      true
    end

    private def choose_page
      pages = available_pages
      labels = pages.map { |page| "#{page.value + 1}  #{page.title}" }
      picker = Picker.new(@window, "Quick view pages", labels, pages.index(@page) || 0) do |index|
        show_page(pages[index]) if available_pages.includes?(pages[index])
      end
      track picker
    end

    private def view_key(char : Char?) : Bool
      if char == 't'
        return false unless trace = @store.open_trace(@pores.selected_channel)
        dialog = SignalDialog.new(@window, trace, @store.connection.includes?("[DEMO]"))
        dialog.on(CT::Event::Finished) { @store.close_trace }
        track dialog
        return true
      end
      graph_key(char)
    end

    private def graph_key(char : Char?) : Bool
      return false unless @store.acquisition_id
      case {@store.tab, char}
      when {2, 'h'}
        return false unless @page.read_length?
        @full_histogram = !@full_histogram
      when {5, 'd'}
        @activity_detailed = !@activity_detailed
      when {5, 'u'}
        @activity_percent = !@activity_percent
      else
        return false
      end
      true
    end

    private def quick?
      @screens.current_index == 1
    end

    private def available_pages
      QuickPage.values.select do |page|
        case page
        when QuickPage::ChannelStates
          p = @store.position
          p && p.current_acquisition && p.current_acquisition == @store.acquisition_id && @store.run_id == p.current_run
        when QuickPage::QHistogram, QuickPage::QOverTime then qscore_enabled?
        else                                                  page.run_stats? || !!@store.acquisition_id
        end
      end
    end

    private def focus_page
      @page.channel_states? ? @pores.focus : @page_heading.focus
    end

    private def show_page(page : QuickPage)
      @page = page
      @panels.current_index = page.panel
      @store.tab = page.panel
      focus_page unless @dialog
    end

    private def show_browser(view, filter = "")
      @store.filter = filter if quick? || view != @browser.view
      @screens.current_index = 0
      @store.tab = 0
      @browser.navigate(view)
    end

    private def filter_dialog
      dialog = CW::InputDialog.new(parent: @window, width: "90%", height: 8, parse_tags: false)
      previous_focus = @window.focused
      previous_page = @page
      @dialog = dialog
      dialog.open("Filter list:", @store.filter) do |value|
        @store.filter = value if value
        finish_dialog(dialog, previous_focus, previous_page)
      end
    end
  end
end
