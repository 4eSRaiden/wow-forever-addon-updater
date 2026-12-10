//! One live line above the report. Updates are driven by completed work, not a timer.
use std::{
    collections::BTreeSet,
    io::{self, IsTerminal, Write},
    sync::Mutex,
};
use windows_sys::Win32::System::Console::{
    GetConsoleScreenBufferInfo, GetStdHandle, CONSOLE_SCREEN_BUFFER_INFO, STD_OUTPUT_HANDLE,
};

pub struct Progress {
    inner: Mutex<State>,
    tty: bool,
    phases: u8,
}
#[derive(Default)]
struct State {
    step: u8,
    name: &'static str,
    count: usize,
    total: Option<usize>,
    downloads: BTreeSet<String>,
    width: usize,
    lines: Vec<String>,
    finished: bool,
}

fn columns() -> usize {
    // Successful queries return the visible window, which can be narrower than the buffer.
    unsafe {
        let mut info: CONSOLE_SCREEN_BUFFER_INFO = std::mem::zeroed();
        if GetConsoleScreenBufferInfo(GetStdHandle(STD_OUTPUT_HANDLE), &mut info) != 0 {
            usize::try_from(i32::from(info.srWindow.Right) - i32::from(info.srWindow.Left) + 1)
                .unwrap_or(80)
        } else {
            80
        }
    }
}
impl Progress {
    pub fn new(check: bool) -> Self {
        Self {
            inner: Mutex::new(State::default()),
            tty: io::stdout().is_terminal(),
            phases: if check { 2 } else { 5 },
        }
    }
    fn render(&self, s: &mut State, new_stage: bool) {
        if !self.tty && !new_stage {
            return;
        }
        let mut line = format!(
            "[{}/{}] {}",
            s.step,
            self.phases,
            crate::ui::text(s.name, &[])
        );
        if let Some(total) = s.total.filter(|_| self.tty) {
            line.push_str(&format!("  {}/{}", s.count, total));
        }
        if let Some(first) = s.downloads.first() {
            line.push_str(&format!("  | {} {}", tr!("progress_download"), first));
            if s.downloads.len() > 1 {
                line.push_str(&format!(" (+{})", s.downloads.len() - 1));
            }
        }
        let mut out = io::stdout().lock();
        if self.tty {
            let max = columns().saturating_sub(1);
            // Keep the live line on a single row even in a narrow console. Project folder
            // names are external input; render printable ASCII only within that field.
            let line: String = line.chars().take(max).collect();
            let width = line.chars().count();
            let spaces = s.width.min(max).saturating_sub(width);
            let _ = write!(out, "\r{}{}", line, " ".repeat(spaces));
            s.width = width;
        } else {
            let _ = writeln!(out, "{line}");
        }
        let _ = out.flush();
    }
    pub fn stage(&self, step: u8, key: &'static str, total: Option<usize>) {
        let mut s = self.inner.lock().unwrap();
        s.step = step;
        s.name = key;
        s.total = total;
        s.count = 0;
        s.downloads.clear();
        self.render(&mut s, true);
    }
    pub fn tick(&self) {
        let mut s = self.inner.lock().unwrap();
        s.count += 1;
        self.render(&mut s, false);
    }
    pub fn download(&self, k: &str, start: bool) {
        if !self.tty {
            return;
        }
        let name = k
            .chars()
            .map(|c| {
                if c.is_ascii_graphic() || c == ' ' {
                    c
                } else {
                    '?'
                }
            })
            .collect::<String>();
        let mut s = self.inner.lock().unwrap();
        if start {
            s.downloads.insert(name);
        } else {
            s.downloads.remove(&name);
        }
        self.render(&mut s, false);
    }
    pub fn report(&self, line: String) {
        self.inner.lock().unwrap().lines.push(line);
    }
    pub fn finish(&self) {
        self.close(true);
    }
    fn close(&self, complete: bool) {
        let mut s = self.inner.lock().unwrap();
        if s.finished {
            return;
        }
        s.finished = true;
        let mut out = io::stdout().lock();
        if self.tty && s.step > 0 {
            if complete {
                let max = columns().saturating_sub(1);
                let label: String = tr!("progress_finished").chars().take(max).collect();
                let pad = s.width.min(max).saturating_sub(label.chars().count());
                let _ = writeln!(out, "\r{}{}", label, " ".repeat(pad));
            } else {
                let _ = writeln!(out);
            }
        }
        for line in s.lines.drain(..) {
            let _ = writeln!(out, "{line}");
        }
        let _ = out.flush();
    }
}
impl Drop for Progress {
    fn drop(&mut self) {
        self.close(false);
    }
}
