//! Defer termination until a utility or transaction boundary can be reconciled.
use super::Result;
use signal_hook::{
    SigId,
    consts::{SIGINT, SIGTERM},
    flag,
    low_level::unregister,
};
use std::path::PathBuf;
use std::sync::{
    Arc,
    atomic::{AtomicBool, Ordering},
};

pub(super) struct Cancellation {
    requested: Arc<AtomicBool>,
    registrations: Vec<SigId>,
    unit_marker: Option<PathBuf>,
}
impl Cancellation {
    pub fn listen() -> Result<Self> {
        let unit_marker = std::env::var_os("SWISS_ADDRESS_IMPORT_MARKER").map(PathBuf::from);
        Self::with_marker(unit_marker)
    }

    pub(super) fn with_marker(unit_marker: Option<PathBuf>) -> Result<Self> {
        if unit_marker.as_ref().is_some_and(|path| !path.is_absolute()) {
            return Err("container import requires an absolute service marker path".into());
        }
        let mut guard = Self {
            unit_marker,
            requested: Arc::default(),
            registrations: Vec::new(),
        };
        for signal in [SIGINT, SIGTERM] {
            guard
                .registrations
                .push(flag::register(signal, guard.requested.clone())?);
        }
        guard.check()?;
        Ok(guard)
    }
    pub fn requested(&self) -> bool {
        // Docker exec can outlive its host client. The operator unit removes
        // its unique marker on stop, timeout, disconnect or normal exit.
        self.requested.load(Ordering::Relaxed)
            || self
                .unit_marker
                .as_ref()
                .is_some_and(|path| !path.symlink_metadata().is_ok_and(|meta| meta.is_dir()))
    }
    pub fn check(&self) -> Result<()> {
        if self.requested() {
            Err("import interrupted".into())
        } else {
            Ok(())
        }
    }
}
impl Drop for Cancellation {
    fn drop(&mut self) {
        for id in self.registrations.drain(..) {
            unregister(id);
        }
    }
}
