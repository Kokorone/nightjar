use super::*;
use nightjar_core::{hosts::power, http::PcPower};
use nightjar_desktop_ui::hosts_model::{Handed, PcPowerStep, SleepStep};

impl Shell {
    pub(super) fn control_action(&mut self, id: u64, app: i32) {
        let expected = self.hosts.get(id).and_then(|h| {
            if let nightjar_desktop_ui::hosts_model::Apps::Loaded(apps) = &h.apps {
                apps.iter()
                    .find(|a| a.id == app && a.is_control_action())
                    .cloned()
            } else {
                None
            }
        });
        let Some(expected) = expected else {
            return;
        };
        self.task(id, move |c| {
            let info = c.server_info_https().map_err(|e| e.to_string())?;
            let apps = c.app_list(&info.capabilities).map_err(|e| e.to_string())?;
            if !apps.iter().any(|a| {
                a.id == expected.id && a.uuid == expected.uuid && a.control == expected.control
            }) {
                return Err("This PC action changed. Refresh and try again.".into());
            }
            let request = nightjar_core::http::LaunchRequest {
                app_id: expected.id,
                app_uuid: expected.uuid.clone(),
                role: expected.role(false),
                ..Default::default()
            };
            c.launch(&request, &info)
                .map_err(|e| e.to_string())?
                .ok_or_else(|| "The PC declined this action".to_owned())?;
            Ok("PC action sent".into())
        });
    }
    pub(super) fn party(&mut self, write: Option<Value>) {
        let Some(id) = self.current_host else {
            return;
        };
        if self.party_busy {
            return;
        }
        let Ok(c) = self.client(id) else {
            return;
        };
        self.party_busy = true;
        let tx = self.tx.clone();
        std::thread::spawn(move || {
            let c = c.detached();
            let result = if let Some(value) = write {
                serde_json::from_value(value)
                    .map_err(|e| e.to_string())
                    .and_then(|w| c.write_party_audio(&w).map_err(|e| e.to_string()))
            } else {
                c.party_audio().map_err(|e| e.to_string())
            };
            let _ = tx.send(hosts::Answer::Party(result.map(Box::new)));
        });
    }
    pub(super) fn then_command(
        &mut self,
        id: u64,
        job: impl FnOnce(Arc<HostClient>) -> Result<Command, String> + Send + 'static,
    ) {
        let c = match self.client(id) {
            Ok(c) => c,
            Err(e) => {
                self.launcher.message("PC request", e);
                return;
            }
        };
        let tx = self.tx.clone();
        std::thread::spawn(move || {
            let _ = tx.send(hosts::Answer::Command(job(c).map(Box::new)));
        });
    }
    pub(super) fn sleep(&mut self, id: u64, ask: u64, confirm: Option<(String, Handed)>) {
        let Ok(c) = self.client(id) else {
            return;
        };
        let name = self
            .hosts
            .get(id)
            .map(|h| h.record.name.clone())
            .unwrap_or_default();
        let tx = self.tx.clone();
        std::thread::spawn(move || {
            let confirmed = confirm.is_some();
            let result = if let Some((token, at)) = confirm {
                power::sleep_confirmed(c.as_ref(), token, power::Handed::from_instant(at.0))
                    .map(|_| SleepStep::Accepted)
            } else {
                power::sleep_token(c.as_ref()).map(|(token, at)| SleepStep::Offer {
                    token,
                    at: Handed(at.at),
                })
            }
            .map_err(|e| format!("{e:?}"));
            let _ = tx.send(hosts::Answer::Sleep(id, ask, name, confirmed, result));
        });
    }
    pub(super) fn pc_power(
        &mut self,
        id: u64,
        ask: u64,
        action: PcPower,
        confirm: Option<(String, Handed)>,
    ) {
        let Ok(c) = self.client(id) else {
            return;
        };
        let name = self
            .hosts
            .get(id)
            .map(|h| h.record.name.clone())
            .unwrap_or_default();
        let tx = self.tx.clone();
        std::thread::spawn(move || {
            let confirmed = confirm.is_some();
            let result = if let Some((token, at)) = confirm {
                power::pc_power_confirmed(
                    c.as_ref(),
                    action,
                    token,
                    power::Handed::from_instant(at.0),
                )
                .map(|_| PcPowerStep::Accepted)
            } else {
                power::pc_power_token(c.as_ref(), action).map(|(token, at, wake_from_off)| {
                    PcPowerStep::Offer {
                        token,
                        at: Handed(at.at),
                        wake_from_off,
                    }
                })
            }
            .map_err(|e| format!("{e:?}"));
            let _ = tx.send(hosts::Answer::Power(
                id, ask, name, action, confirmed, result,
            ));
        });
    }
}
