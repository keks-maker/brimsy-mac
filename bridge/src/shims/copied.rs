//! Typen aus `upstream/app`, deren Dateien sonst Windows brauchen; wörtlich
//! übernommen.

pub mod shell {
/// Las páginas y herramientas de Windows que abren los paneles y los menús de
/// la fila; ninguna otra dirección.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Uri {
    Network,
    /// La lista de redes de Windows, que es quien pide las contraseñas.
    Networks,
    /// La Wi-Fi en la Configuración, con las propiedades de la red en la que se
    /// está; y las redes guardadas, cada una con las suyas.
    Wifi,
    SavedNetworks,
    Sound,
    Power,
    NotificationAccess,
    Location,
    /// La página donde una red de hotel o de tren pide entrar: Windows la
    /// encuentra pidiendo esta, sin cifrar a propósito.
    SignIn,
    Apps,
    TaskManager,
    Settings,
    Terminal,
    Files,
    Run,
    DeviceManager,
    Disks,
    About,
    Update,
    Bluetooth,
    Vpn,
    Mixer,
    SoundPanel,
    MicAccess,
    BatteryUsage,
    /// El informe de la batería (el Mac no lo tiene).
    BatteryReport,
    Display,
    PowerPlans,
    Security,
    DateTime,
    Region,
    Notices,
    Focus,
    /// Buscar una pantalla sin cable: Windows no deja hacerlo a otros.
    Cast,
    Snip,
}
}

pub mod pc {
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Act {
    Lock,
    Sleep,
    Restart,
    ShutDown,
}

impl Act {
    /// Lo que cierra los programas se pide dos veces.
    pub fn asks_twice(self) -> bool {
        matches!(self, Act::Restart | Act::ShutDown)
    }
}
}

pub mod panel {
    use notchi_core::panels::{Kind, Place};
    use notchi_core::taskbar_row::Button;

/// Lo que se puede abrir desde la fila.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Panel {
    Start,
    Search,
    Tray,
    Button(notchi_core::taskbar_row::Button),
    Calendar,
    Notifications,
}

impl Panel {
    /// El que se abre dentro del notch; los demás son del dock.
    pub fn own(self) -> Option<Kind> {
        match self {
            Panel::Button(Button::Network) => Some(Kind::Network),
            Panel::Button(Button::Volume) => Some(Kind::Volume),
            Panel::Button(Button::Battery) => Some(Kind::Battery),
            Panel::Calendar => Some(Kind::Calendar),
            Panel::Notifications => Some(Kind::Notifications),
            Panel::Start => Some(Kind::Start),
            Panel::Tray => Some(Kind::More),
            _ => None,
        }
    }

    /// Su menú, con el clic derecho.
    pub fn menu(self) -> Option<Place> {
        Some(match self {
            Panel::Start => Place::Start,
            Panel::Calendar => Place::Clock,
            Panel::Notifications => Place::Bell,
            Panel::Button(Button::Network) => Place::Network,
            Panel::Button(Button::Volume) => Place::Volume,
            Panel::Button(Button::Battery) => Place::Battery,
            Panel::Button(Button::Security) => Place::Security,
            Panel::Button(Button::Eject) => Place::Eject,
            Panel::Search | Panel::Tray => return None,
        })
    }

    /// Como lo llama la tubería del dock.
    fn word(self) -> &'static str {
        match self {
            Panel::Start => "start",
            Panel::Search => "search",
            Panel::Tray => "tray",
            Panel::Button(b) => b.key(),
            Panel::Calendar => "calendar",
            Panel::Notifications => "notifications",
        }
    }
}
}
