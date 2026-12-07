require "crysterm"
require "./theme"

module MinknowTui
  # Label/value summaries above the plots. Keep the second column anchored as
  # values change, and move whole fields to the next line when they don't fit.
  struct TabFields
    def initialize(@view : Crysterm::Widget, @label_width : Int32, @indent = 0)
    end

    def field(label : String, value : String) : String
      "{#{Theme::MUTED}-fg}#{Crysterm::Widget.escape_tags(label + ":")}{/}" +
        " " * padding(label) + Crysterm::Widget.escape_tags(value)
    end

    def pair(label : String, value : String, other_label : String, other_value : String) : String
      first = field(label, value)
      second = field(other_label, other_value)
      inset = " " * @indent
      available = @view.content_width - @indent
      column = available // 2
      gap = column - field_width(label, value)
      if gap >= 2 && column + field_width(other_label, other_value) <= available
        inset + first + " " * gap + second
      else
        inset + first + "\n" + inset + second
      end
    end

    def show(rows : Array(String), status = "")
      # Reserve a diagnostic line even when the stream is healthy. Long
      # diagnostics remain scrollable without pushing the plot off screen.
      count = rows.sum { |row| row.count('\n') + 1 } + 1
      available = @view.parent.try(&.aheight) || @view.aheight
      height = Math.min(count, Math.max(3, available // 2))
      @view.height = height unless @view.height == height
      content = rows.join('\n')
      content += "\n" + Crysterm::Widget.escape_tags(status) unless status.empty?
      @view.content = content
    end

    private def field_width(label, value)
      width(label) + 1 + padding(label) + width(value)
    end

    private def padding(label)
      Math.max(1, @label_width - width(label))
    end

    private def width(text)
      Tput::Unicode.str_width(text, @view.full_unicode?)
    end
  end
end
