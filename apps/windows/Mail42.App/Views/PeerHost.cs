using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;

namespace Mail42.Views;

/// <summary>
/// Ein Bereich, der über dem Fenster ein- und ausgeblendet wird (z. B. „Konto wählen“) und sich bei den
/// Bedienhilfen von Windows als eigener Bereich anmeldet. Ohne das bemerken Bildschirmleser und die
/// automatischen Klicktests nicht, dass er erschienen ist. Nach dem Einblenden <see cref="Announce"/> aufrufen.
/// </summary>
public sealed class PeerHost : UserControl
{
    public string PeerName { get; set; } = string.Empty;

    public void Announce() => FrameworkElementAutomationPeer.FromElement(this)?.InvalidatePeer();

    protected override AutomationPeer OnCreateAutomationPeer() => new Peer(this);

    private sealed class Peer : FrameworkElementAutomationPeer
    {
        private readonly PeerHost _owner;

        public Peer(PeerHost owner) : base(owner) => _owner = owner;

        protected override AutomationControlType GetAutomationControlTypeCore() => AutomationControlType.Pane;

        protected override string GetNameCore() => _owner.PeerName;

        protected override bool IsControlElementCore() => true;

        protected override bool IsContentElementCore() => true;
    }
}
