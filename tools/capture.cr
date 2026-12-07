# Reproducible screen review without MinKNOW or a real terminal.
require "file_utils"
require "../src/minknow_tui/demo"
require "../src/minknow_tui/ui"

Crysterm::Config.set "screen.headless", Crysterm::Headless::Always

private def snapshot(window, ui, demo, path)
  demo.update
  ui.refresh
  window.repaint
  window.dump(path: "#{path}.dump")
  window.capture(path: "#{path}.png", default_bg: 0x20242a)
end

destination = ARGV.first? || "/tmp/minknow-tui-captures"
# Extra arguments select the terminal geometries to review, e.g. 100x30 160x48.
geometries = ARGV.size > 1 ? ARGV.skip(1) : %w[120x36 100x30 80x24]
sizes = geometries.map do |geometry|
  match = /\A([1-9]\d*)x([1-9]\d*)\z/.match(geometry) || abort "Invalid terminal size: #{geometry} (expected COLSxROWS)"
  {match[1].to_i, match[2].to_i}
end
FileUtils.mkdir_p(destination)
sizes.each do |size|
  store = MinknowTui::Store.new
  demo = MinknowTui::Demo.new(store)
  window = Crysterm::Window.new(input: IO::Memory.new, output: IO::Memory.new, error: IO::Memory.new,
    width: size[0], height: size[1], default_quit_keys: false,
    terminfo: Unibilium.from_terminal("xterm-256color"), force_unicode: true)
  ui = MinknowTui::UI.new(store, window)
  snapshot(window, ui, demo, File.join(destination, "#{size[0]}x#{size[1]}-sequencing-overview"))
  window.press('e')
  snapshot(window, ui, demo, File.join(destination, "#{size[0]}x#{size[1]}-experiments"))
  window.press(Tput::Key::Enter)
  snapshot(window, ui, demo, File.join(destination, "#{size[0]}x#{size[1]}-experiment-runs"))
  window.press('o')
  window.press(Tput::Key::Enter)
  window.press('g')
  snapshot(window, ui, demo, File.join(destination, "#{size[0]}x#{size[1]}-quick-view-pages"))
  window.press(Tput::Key::Escape)
  %w[overview pores activity yield quality qscore-histogram qscore-time device bias].each_with_index do |name, page|
    window.press(('1'.ord + page).chr)
    snapshot(window, ui, demo, File.join(destination, "#{size[0]}x#{size[1]}-#{name}"))
  end
  window.press('5')
  window.press('h')
  snapshot(window, ui, demo, File.join(destination, "#{size[0]}x#{size[1]}-histogram-full"))
  window.press('h')
  snapshot(window, ui, demo, File.join(destination, "#{size[0]}x#{size[1]}-histogram-auto"))
  window.press('3')
  window.press('d')
  snapshot(window, ui, demo, File.join(destination, "#{size[0]}x#{size[1]}-activity-detailed"))
  window.press('u')
  snapshot(window, ui, demo, File.join(destination, "#{size[0]}x#{size[1]}-activity-absolute"))
  window.press('2')
  window.press(Tput::Key::End)
  snapshot(window, ui, demo, File.join(destination, "#{size[0]}x#{size[1]}-last-channel"))
  window.press('t')
  snapshot(window, ui, demo, File.join(destination, "#{size[0]}x#{size[1]}-current-trace"))
  window.press(Tput::Key::Escape)
  window.press('1')
  window.press('i')
  snapshot(window, ui, demo, File.join(destination, "#{size[0]}x#{size[1]}-details"))
  window.press(Tput::Key::Escape)
  window.press('a')
  snapshot(window, ui, demo, File.join(destination, "#{size[0]}x#{size[1]}-acquisitions"))
  window.press(Tput::Key::Escape)
  window.press('r')
  window.repaint
  window.press(Tput::Key::Down)
  snapshot(window, ui, demo, File.join(destination, "#{size[0]}x#{size[1]}-runs"))
  window.press(Tput::Key::Tab)
  window.press(Tput::Key::End)
  snapshot(window, ui, demo, File.join(destination, "#{size[0]}x#{size[1]}-run-details"))
  window.press(Tput::Key::Escape)
  window.press('p')
  snapshot(window, ui, demo, File.join(destination, "#{size[0]}x#{size[1]}-positions"))
  window.press(Tput::Key::Home)
  window.press(Tput::Key::Enter)
  snapshot(window, ui, demo, File.join(destination, "#{size[0]}x#{size[1]}-host"))
  window.press('2')
  window.press('p')
  window.press(Tput::Key::Down)
  window.press(Tput::Key::Enter)
  snapshot(window, ui, demo, File.join(destination, "#{size[0]}x#{size[1]}-host-to-position"))
  window.press('?')
  snapshot(window, ui, demo, File.join(destination, "#{size[0]}x#{size[1]}-help"))
  window.press(Tput::Key::Escape)
  window.press('/')
  window.type("X4")
  window.press(Tput::Key::Enter)
  snapshot(window, ui, demo, File.join(destination, "#{size[0]}x#{size[1]}-filtered"))
  window.press(Tput::Key::Escape)
  4.times do |tab|
    window.press(('4'.ord - tab).chr)
    snapshot(window, ui, demo, File.join(destination, "#{size[0]}x#{size[1]}-return-#{4 - tab}"))
  end
  80.times { |index| store.event("Host", "INFO", "Visual review event #{index}") }
  ui.refresh
  window.repaint
  ui.events_view.focus
  window.press(Tput::Key::Home)
  snapshot(window, ui, demo, File.join(destination, "#{size[0]}x#{size[1]}-events-scrolled"))
  store.event("Host", "INFO", "New event while following is paused")
  snapshot(window, ui, demo, File.join(destination, "#{size[0]}x#{size[1]}-events-paused"))
  window.press(Tput::Key::End)
  snapshot(window, ui, demo, File.join(destination, "#{size[0]}x#{size[1]}-events-following"))
  demo.stop
  window.destroy
end

repository = ENV["GITHUB_REPOSITORY"]? || "kojix2/minknow-tui"
File.write(File.join(destination, "README.md"), String.build do |io|
  io << "# Demo screenshots\n\nGenerated with `tools/capture.cr`; all data is simulated.\n"
  if sha = ENV["GITHUB_SHA"]?
    io << "\nSource: [" << sha << "](https://github.com/" << repository << "/commit/" << sha << ")\n"
  end
  io << "\nEmbed a screenshot in the main README with:\n\n```markdown\n"
  io << "![Overview](https://raw.githubusercontent.com/" << repository << "/screenshots/120x36-overview.png)\n```\n"
  geometries.each do |size|
    io << "\n## " << size << "\n"
    Dir.glob(File.join(destination, "#{size}-*.png")).sort!.each do |path|
      filename = File.basename(path)
      label = File.basename(path, ".png").lchop("#{size}-").split('-').map(&.capitalize).join(' ')
      io << "\n### " << label << "\n\n![" << label << "](" << filename << ")\n"
    end
  end
end)
puts destination
