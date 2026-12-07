require "crysterm"
require "./model"

module MinknowTui
  # Each row has an identity independent of its label and sort position.
  class RunBrowser < Crysterm::Widgets::ListTable
    enum View
      Positions
      Experiments
      Runs
    end

    getter view = View::Positions
    @experiment = ""
    @experiment_filter = ""
    @row_keys = [] of Tuple(String, String)
    @saved_rows = {} of Tuple(View, String?) => Tuple(String, String)

    def initialize(@store : Store, &@open_run : String, String? ->)
      super(width: "100%", height: "100%", keys: true, vi_keys: true, parse_tags: false, align: :left, cell_borders: false)
      # The application owns / (filter) and ? (help). The built-in list
      # search would open a second editor and take focus from the filter.
      self.search = false
      on(Crysterm::Event::ItemActivated) { |event| open_row(event.index) }
    end

    def selected_key
      @row_keys[current_index - 1]? if current_index > 0
    end

    def handle_key_press(event)
      return if event.key == Tput::Key::Escape
      super
    end

    def navigate(view : View)
      remember_cursor
      @view = view
      @row_keys.clear
      refresh_rows
      focus
    end

    def back_to_experiments
      @store.filter = @experiment_filter
      navigate(View::Experiments)
    end

    def refresh_rows
      remember_cursor
      keys = [] of Tuple(String, String)
      rows = browser_rows(keys, @store.filter.downcase)
      rows << [@store.filter.empty? ? "No #{@view.to_s.downcase} available" : "No matches"] if keys.empty?
      self.rows = rows unless self.rows == rows
      @row_keys = keys
      unless keys.empty?
        index = keys.index(@saved_rows[cursor_context]?) || 0
        self.current_index = index + 1 unless current_index == index + 1
      end
    end

    private def browser_rows(keys, query)
      positions = @store.positions.values.sort_by!(&.name)
      case @view
      in .positions?
        self.label = "Sequencing Overview"
        result = [["Position", "Flow cell", "State", "Sample"]]
        positions.each do |position|
          row = [position.name, position.flow_cell, position.status, position.runs[position.current_run]?.try(&.label) || "—"]
          next unless row.join(" ").downcase.includes?(query)
          keys << {position.name, ""}
          result << row
        end
        result
      in .experiments?
        self.label = "Experiments"
        groups = positions.flat_map(&.runs.values).group_by(&.experiment)
        result = [["Experiment", "Runs"]]
        groups.keys.sort!.each do |name|
          next unless experiment_label(name).downcase.includes?(query)
          keys << {name, ""}
          result << [experiment_label(name), groups[name].size.to_s]
        end
        result
      in .runs?
        self.label = "Experiments / #{experiment_label(@experiment)}"
        result = [["Position", "Started", "Sample", "State"]]
        positions.each do |position|
          position.history.each do |run|
            next unless run.experiment == @experiment
            row = [position.name, run.start_label, run.label, run.state]
            next unless (row.join(" ") + " " + run.id).downcase.includes?(query)
            keys << {position.name, run.id}
            result << row
          end
        end
        result
      end
    end

    private def experiment_label(name)
      name.empty? ? "(unnamed experiment)" : name
    end

    private def remember_cursor
      if key = selected_key
        @saved_rows[cursor_context] = key
      end
    end

    private def cursor_context : Tuple(View, String?)
      {@view, @view.runs? ? @experiment : nil}
    end

    private def open_row(index)
      return unless index > 0 && (key = @row_keys[index - 1]?)
      position, run_id = key
      if @view.experiments?
        @experiment = position
        @experiment_filter = @store.filter
        @store.filter = ""
        navigate(View::Runs)
      elsif p = @store.positions[position]?
        return if @view.runs? && !p.runs.has_key?(run_id)
        @open_run.call(position, @view.runs? ? run_id : nil)
      end
    end
  end
end
