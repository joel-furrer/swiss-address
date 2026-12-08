//! Defer termination until a utility or transaction boundary can be reconciled.
use super::Result;
use signal_hook::{
    SigId,
    consts::{SIGINT, SIGTERM},
    flag,
    low_level::unregister,
};
use std::sync::{
    Arc,
    atomic::{AtomicBool, Ordering},
};

pub(super) struct Cancellation {
    requested: Arc<AtomicBool>,
    registrations: Vec<SigId>,
}
impl Cancellation {
    pub fn listen() -> Result<Self> {
        let mut guard = Self {
            requested: Arc::default(),
            registrations: Vec::new(),
        };
        for signal in [SIGINT, SIGTERM] {
            guard
                .registrations
                .push(flag::register(signal, guard.requested.clone())?);
        }
        Ok(guard)
    }
    pub fn requested(&self) -> bool {
        self.requested.load(Ordering::Relaxed)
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
